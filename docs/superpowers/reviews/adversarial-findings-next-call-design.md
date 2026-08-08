# Adversarial Findings

## Summary
The design is not robust enough to build as written. The most dangerous break is deterministic: a mandatory caller can enter an unbounded `wait → timeout → state: running → next: wait` loop, so the claimed “never a loop” property is false.

## Findings

### 1. A timed-out `wait` regenerates itself forever
- **Severity:** Critical
- **Type:** resource exhaustion
- **Trigger / Repro:** Put a dispatch in `running` and keep it there longer than the `wait` timeout (a hung worker is the cleanest case). The caller obeys `next: wait id=<id>`. `wait` times out and returns the ordinary rendering with `state: running`; the state table derives `next: wait id=<id>` again. Repeat indefinitely.
- **Why it breaks:** This is a confirmed logical loop from the supplied design. The design explicitly says a timed-out `wait` renders the same `state: running` result as `status` (`2026-08-08-next-call-design.md:54-57`), maps `running` to `wait` (`84-86`), and defines the line as “DO THIS NEXT” (`25-26`). The alleged loop guard only removes the directive after terminality (`116-120`); it does nothing for a dispatch that remains live forever. The claim that one pure state derivation safely serves both `status` and timed-out `wait` is therefore false.
- **Suggested guard:** The next action cannot be a pure function of `DispatchState` if the directive is mandatory. Preserve the fact that the previous `wait` timed out and either stop issuing an unconditional continuation, impose an explicit bounded retry/deadline policy, or change the line from mandatory to conditional/advisory. Add a test with two consecutive `wait` timeouts on the same live state and require that it cannot produce an unbounded mandatory self-loop.

### 2. `reply` breaks the continuation chain because it is not a carrier
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** A dispatch reaches `awaiting_input`. `status` or `wait` emits `next: reply id=<id> …`. The caller obeys it. The worker consumes the reply and continues running for any non-zero amount of time after `reply` returns. `reply` is excluded from the four tools that carry a next directive, so the caller receives no instruction to resume waiting and can stop while the worker is live.
- **Why it breaks:** The omission is confirmed in the design: `awaiting_input` routes to `reply` (`87`), but the carrier set is only `dispatch`, `follow_up`, `wait`, and `status` (`97-98`). The supplied context says only `wait` blocks (`TARGET(20260808-204020).md:10`), so there is no established reason to assume `reply` waits until the worker terminates. A live post-`reply` state is therefore an uncovered transition. This recreates the original “live worker, caller walked away” bug one step later.
- **Suggested guard:** Choose carriers from established postconditions, not a hand-maintained tool list: every successful response that can leave an identified dispatch live must derive and emit the continuation from its post-operation state. Add a transition test for `awaiting_input → reply → running → wait`. If `reply` is claimed always to return only after terminality, prove that with its implementation/contract and tests.

### 3. “DO THIS NEXT” contradicts the design’s own permission to cancel or walk away
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** An orchestrating agent intends to fan out two independent jobs. After dispatching job A, it obeys the mandatory `next: wait A` before dispatching job B. Because only `wait` blocks, job B is not dispatched until A completes or the wait returns. The same problem occurs when an agent performs a one-shot `status` check but is then instructed to block.
- **Why it breaks:** This is a confirmed semantic contradiction. The design says the line is a directive, “DO THIS NEXT,” “not a hint” (`25-26`), then later says it is “never an obligation” and that the caller may cancel or walk away (`113-114`). Both cannot be the contract. Under the literal mandatory reading requested by the target, the feature partially converts an asynchronous dispatch API into a serial workflow and can destroy fan-out/concurrency.
- **Suggested guard:** Pick one semantic. If it is genuinely mandatory, emit it only when exactly one protocol action is required for correctness; `running` does not satisfy that condition if cancel/walk-away are valid. If it is a recommended continuation when the caller chooses to keep following this dispatch, encode that conditional meaning explicitly instead of calling it “DO THIS NEXT.”

### 4. `awaiting_input → reply` is not an executable directive because the required fact is outside cowork
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** A worker reaches `awaiting_input` with a question only the person can answer, for example a choice between two destructive actions. Cowork emits `next: reply id=<id> …`. An agent treating the line as mandatory must either invent the missing answer, send an empty/malformed reply, or refuse to follow the directive.
- **Why it breaks:** The supplied context explicitly defines `awaiting_input` as a live worker “waiting for a person” (`TARGET(20260808-204020).md:14`). Yet the table emits `reply` (`2026-08-08-next-call-design.md:87`) and claims the directive is a pure function of state with no extra data (`60-63`). That cannot produce a complete `reply` call because the reply body has not been established. The literal ellipsis in the proposed wire form is evidence of the missing operand, not a serialization detail.
- **Suggested guard:** Separate “cowork call available” from “external fact required.” For `awaiting_input`, emit an explicit human-input requirement or question payload, not an immediately executable `reply` directive. Only after the caller has obtained an answer can a complete `reply` invocation be formed. Add a test that no reply content can be synthesized solely from `DispatchState`.

### 5. Terminality is being mistaken for “nothing remains to do”
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** A worker exits as `needs_input` or `blocked`. `status`/`wait` renders that terminal state and, by table, emits no line. A caller following the framing rule “silence means there is nothing to do” stops instead of escalating, obtaining the missing input, removing the blocker, or starting the appropriate recovery path.
- **Why it breaks:** The table correctly marks both states terminal (`89-94`), but the framing makes the stronger claim that when a dispatch has ended “there is nothing to do” (`28-29`). Terminality establishes that the worker is gone; it does not establish workflow completion or lack of required human action. `needs_input` is the clearest counterexample because the state name and supplied definition establish that required input was not satisfied (`TARGET(20260808-204020).md:14`). The exact recovery call is not supplied, so it would be wrong to invent one; that missing recovery semantics is itself the hole.
- **Suggested guard:** Split two axes: dispatch liveness and workflow actionability. Silence may mean “no automatic continuation on this dispatch,” but it must not mean “the task needs no further action.” Define and test terminal dispositions for at least `needs_input`, `blocked`, `failed`, and `timed_out`; if human action is required, surface that explicitly even if `next:` remains absent.

### 6. The silence mitigation is test-only; the protocol still cannot detect omission at runtime
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** A successful `dispatch` response loses the `next:` line because of a rendering regression, version skew, conditional formatting bug, or partial response assembly. The caller sees the same bare identifier shape shown for today’s binary and stops while the worker continues.
- **Why it breaks:** The design itself admits that a forgotten directive is externally indistinguishable from intentional absence (`39-45`). Making both live and terminal cases hard test obligations reduces implementation risk but does not add any runtime redundancy. This is especially bad for `dispatch`, whose current response is only the identifier (`3-5`, `10`): unlike `status`, there is no accompanying `state: running` with which a caller could detect “live state + missing directive” as an invalid response.
- **Suggested guard:** If explicit `next: nothing` is rejected, add some other always-present positive control datum that makes omission falsifiable—for example a protocol/control version plus an explicit dispatch state, or an always-present control envelope whose `next` member may be absent. Add consumer tests that reject a successful dispatch response lacking the expected control envelope rather than silently treating it as completion.

### 7. Worker stdout can spoof the control line unless the control/data boundary is normative
- **Severity:** High
- **Type:** security
- **Trigger / Repro:** Have a worker print a line such as `next: wait id=d_...` or `next: reply id=d_...` in stdout, then let the dispatch terminate. `wait`/`status` embeds stdout under `--- stdout ---`, while the genuine terminal response intentionally has no `next:` line. Any caller or parser that searches the response text for a `next:` line can follow worker-controlled text as if cowork issued it.
- **Why it breaks:** This is a strong hypothesis supported by the supplied interface shape, not a confirmed implementation exploit. The response text is the only agent interface (`TARGET(20260808-204020).md:21`), terminal `wait`/`status` embeds worker output (`12`), and terminal cowork control is silent (`2026-08-08-next-call-design.md:89-94`). The design does not define a reserved control region, escaping rule, or parsing rule that makes `next:` inside worker output non-authoritative. The exact exploitability depends on whether stdout is escaped and how callers locate the directive; neither is supplied.
- **Suggested guard:** Make the control/data boundary part of the wire contract. Put a canonical control record in a reserved region before an unambiguous “untrusted worker output begins here” boundary; define that `next:` is authoritative only there; and escape or encode data as needed. Test stdout containing `next:`, the boundary marker itself, ANSI control sequences, Unicode separators, and newlines. A separate structured MCP content channel would be stronger if the project ever permits it, but this guard can be done in text.

### 8. `next: <tool> key=value` is not a defined wire grammar, and `reply` already exceeds it
- **Severity:** High
- **Type:** missing validation
- **Trigger / Repro:** Encode a reply body containing spaces, `=`, quotes, a newline, Unicode, or text beginning with another apparent field. The shown form `next: reply id=<id> …` has no rule for quoting, escaping, argument ordering, repeated keys, multiline values, or distinguishing literal data from syntax.
- **Why it breaks:** The current identifier specimen (`d_2EA24F51-...`) is safe as a single unquoted token; the identifier itself is not the problem. The protocol is. The design requires the line to be parseable by an agent but never specifies a grammar, and the `reply` row literally substitutes an ellipsis for required arguments (`87`). Therefore the proposed syntax is not yet an executable wire format.
- **Suggested guard:** Use one canonical serialization for tool plus arguments, such as a single-line JSON control object with exact UTF-8/escaping rules and an enumerated tool name. Reject malformed/duplicate fields rather than guessing. Add round-trip tests for empty strings, very large replies, quotes, backslashes, `=`, CR/LF, tabs, non-ASCII, combining characters, and strings containing the control prefix.

### 9. A cursor is not “the next call”
- **Severity:** Medium
- **Type:** wrong result
- **Trigger / Repro:** `output` or `list` returns a cursor. Give that response to a caller that does not already know the pagination contract. The cursor value alone does not encode the tool name and may not encode the other arguments needed to reproduce the same query (`output` may need a dispatch id; `list` may need filters/scope). Conversely, a caller may legitimately choose not to fetch another page, so a cursor is not a mandatory directive either.
- **Why it breaks:** The design says the cursor is “the next call expressed as data rather than as a name” (`100-103`). That is a category error: a cursor is continuation data, not an invocation. It reintroduces the original requirement that the agent already know which tool and arguments consume that data. Whether the existing cursor contract is otherwise sufficient cannot be judged because the tool schemas are not supplied.
- **Suggested guard:** Treat pagination as a separate concept from workflow continuation. Either document a canonical `next_page` invocation containing the tool and all required arguments, or explicitly state that a cursor is optional pagination metadata and is outside the mandatory-next-call contract. Test resumption with non-default filters and multiple concurrent cursors.

### 10. The supplied state universe is internally inconsistent: “nine cases” but ten are named
- **Severity:** Medium
- **Type:** invariant violation
- **Trigger / Repro:** Count the supplied states: four live (`queued`, `launching`, `running`, `awaiting_input`) plus six terminal (`succeeded`, `failed`, `cancelled`, `timed_out`, `needs_input`, `blocked`) equals ten, not nine.
- **Why it breaks:** This is a confirmed contradiction in the supplied evidence (`TARGET(20260808-204020).md:13`) and is repeated structurally by the design (`2026-08-08-next-call-design.md:60-61`, `82-94`). Because the proposal depends on exhaustive state mapping, an unresolved disagreement about the enum’s cardinality means completeness has not been established. It may be only a prose count typo, but the evidence does not let that be assumed.
- **Suggested guard:** Check the actual `DispatchState` declaration and make the compiler enforce an exhaustive switch with no default. Add a test that enumerates the exact cases and their terminality. Correct the prose count only after the source enum establishes whether there are nine or ten.

### 11. `cancel` and `finish` are excluded using postconditions the supplied evidence never establishes
- **Severity:** Medium
- **Type:** other
- **Trigger / Repro:** For `cancel`, issue cancellation while a worker is running and make process termination/record settlement lag the ~10 ms return. If `cancel` returns before terminal settlement, the design emits no continuation even though work is still pending. For `finish`, use any implementation where the call closes input but the worker continues computing afterward; it is likewise excluded.
- **Why it breaks:** The design asserts that `finish` is “complete on return” and `cancel` “leaves nothing pending” (`100-101`). The supplied measured facts establish only that `cancel` returns quickly and that only `wait` blocks (`TARGET(20260808-204020).md:10`); they do not establish synchronous process death, terminal record settlement, or `finish` semantics. Under the governing rule that cowork must not state what it has not established (`18`), these exclusions are unearned.
- **Suggested guard:** Establish explicit postconditions for every excluded state-mutating tool. For `cancel`, test process death plus terminal record settlement before response; if cancellation is asynchronous, the response needs a continuation until terminality is observed. Do the same for `finish`. Derive carrier inclusion from those proven postconditions.

### 12. `wait` on `queued` and `launching` is asserted without evidence that `wait` is record-level
- **Severity:** Medium
- **Type:** other
- **Trigger / Repro:** Call `wait` while a dispatch is still `queued`, while it is in `launching` before a process/HTTP request exists, and while launch fails or cancellation occurs before worker creation.
- **Why it breaks:** This is an unearned claim rather than a confirmed runtime break. The table maps both states to `wait` (`84-85`), but the supplied facts only establish `wait` timeout/rendering behavior generally; they do not show whether `wait` waits on the durable dispatch record or on a worker/process primitive that may not exist yet. If it is record-level, this mapping may be correct. If it attaches to a worker handle, these states are precisely where races, premature returns, or hangs can occur.
- **Suggested guard:** Prove the abstraction boundary. Add tests that enter `wait` before worker creation, then cover queue-to-launch, launch-to-run, launch failure, cancellation during queue/launch, and a dispatch that remains queued through at least one timeout. Require `wait` to observe record-state transitions without assuming a worker exists.

### 13. “Inline stdout” does not establish “the caller already holds all output”
- **Severity:** Medium
- **Type:** edge case
- **Trigger / Repro:** Have a worker produce output larger than any status/wait rendering, capture, preview, or message-size limit. Let it end, then compare the stdout embedded by terminal `wait`/`status` with all pages available through `output`.
- **Why it breaks:** The evidence establishes that terminal `wait`/`status` embeds worker output (`TARGET(20260808-204020).md:12`), but the design upgrades that fact into “they are already holding” the output and therefore should never be directed to `output` (`2026-08-08-next-call-design.md:65-69`). Completeness is not established. The existence of a separately paginated `output` tool makes the large-output boundary especially important, but the supplied material gives no render/capture limits.
- **Suggested guard:** Establish byte-for-byte completeness or explicitly model truncation. Test empty output, output at the inline boundary, boundary+1, and very large output. If terminal inline output can be partial, surface that fact and provide an unambiguous pagination continuation rather than silent terminality.

## Survived
- The design correctly distinguishes `awaiting_input` from terminal `needs_input` and does not emit `reply` for the dead-worker state (`2026-08-08-next-call-design.md:71-76`, `87`, `93`). That prevents the specific error of replying to a process already known to be gone.
- The current identifier example `d_2EA24F51-522C-4B4B-B399-C699EDEE5AC7` does not itself create whitespace or `=` tokenization ambiguity. The wire-format failure begins when arguments beyond that identifier, especially reply content, must be encoded.
- A normal live-to-terminal race after a rendered `next: wait` is not inherently fatal: the supplied facts say `wait` on an already ended dispatch is valid and returns the terminal rendering with inline output (`TARGET(20260808-204020).md:12`). The dangerous loop is the opposite case—a dispatch that remains live across repeated wait timeouts.

## Confidence & Gaps
Confidence is high on the logical contradictions and state-machine failures above because they follow directly from the supplied text. Runtime confirmation is limited by the absence of source code, tool schemas, renderer/parser code, and tests: those are required to determine whether `reply`/`finish`/`cancel` can return with a live dispatch, whether `wait` is safe before worker creation, whether stdout is escaped or control-delimited, whether cursors carry sufficient scope, whether inline terminal stdout is complete, and whether the real `DispatchState` enum has nine or ten cases.
