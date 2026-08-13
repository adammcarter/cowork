# ADR 034: Require a named scope on `list`

## Status

Accepted — 2026-08-13

Supersedes [ADR 015](015-derive-dispatch-ownership-and-lineage.md) clause 7 and the `list` row of [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 2, under ADR 016 clause 11's rule that breaking a core tool's meaning requires a superseding record. Every other clause of both records stands, including ADR 015 clause 2's refusal to accept attribution from a caller and clause 10's rule that no decision to kill, refuse or grant may read attribution.

## Purpose

Make the view `list` answers an explicit, required argument of two closed words, so that neither the whole records root nor one session's work is ever chosen for a caller by a default it did not type.

## Context

[ADR 015](015-derive-dispatch-ownership-and-lineage.md) clause 7 decided: *"`list` defaults to the current root. An explicit `scope=all` returns every dispatch visible to the same user on the machine."* [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 2 wrote the same shape into the tool table as `list(scope?) -> records`, *"for the authenticated client context by default, or the explicit station-wide scope."*

Neither shipped. `list` served no `scope` at all and answered the whole records root every time, which is noisy — a caller hunting one dispatch pages through every dispatch anyone has ever run under that root.

The reason it shipped that way is on the record, in the journey rather than in prose. `EveryDispatchInTheRootIsListedJourney` says three design rounds scoped `list` to the current process's own dispatches and the scope was DELIBERATELY widened again, because a narrowed listing *"would have left a dead server's records invisible to its replacement — leaving the tool with no crash-recovery value at all"*. A caller that lost a `dispatch` response is sent to `list` by ADR 016 clause 9; a cowork that replaced one which died is the case ADR 021 clause 1 keeps records for. Both are exactly the caller a session-scoped default would fail, and it would fail them silently — an honest-looking page with the record they needed missing from it.

So the two positions were not really in conflict about scoping. They were in conflict about the DEFAULT, and clause 7 assumed the deployment ADR 029 describes: one resident station with a stable admitted client context, where "the current root" is a durable identity a caller keeps across restarts and a default can safely mean it. That station does not exist. What exists is a process per host session, which mints a fresh lineage root whenever nothing hands it one — so under clause 7's default the FIRST thing a replacement cowork would see is an empty listing, and nothing on the wire would say why.

Both scopes are useful and neither is safe to assume. A required argument is what that costs.

## Decision

1. **`list` takes a required `scope` of exactly two words.** `session` is the dispatches this host session's coworks started; `global` is every dispatch in the records root. There is no default and no third word, and `scope` is the only required argument on `list` — every filter stays optional.

2. **A call that names no scope is refused, by name, before anything is scanned.** So is a word outside the vocabulary and a value that is not a string. This is [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 4's rule applied to the argument it was written for: answering a malformed or absent question with a well-formed page is the silent degradation that clause forbids, and here the well-formed page is one a caller would act on.

3. **`all` is not a scope.** Clause 7's word for the wide view is `global`, and `all` is refused like any other spelling outside the two. `global` is what the wide view has always been in this build, `all` was only ever prose in a record, and keeping both alive would leave one view with two names — the shape [ADR 031](031-name-the-conversation-tools-for-liveness.md) clause 3 avoided when it renamed rather than aliased.

4. **`session` is a LINEAGE root, not a process and not a records root.** It compares a record's [ADR 015](015-derive-dispatch-ownership-and-lineage.md) `root` against the one this process derived, so two coworks a host session started under one `COWORK_ROOT_ID` are one session and see each other's work, while a cowork that minted its own root does not see its predecessor's. That second half IS the crash-recovery case, and it is the reason `global` has to remain reachable in one call rather than behind a flag.

5. **`scope` supplies no attribution.** The caller says one of two words; cowork supplies the root. [ADR 015](015-derive-dispatch-ownership-and-lineage.md) clause 2 — *"no public tool argument accepts owner, parent, or root"* — is untouched, and so is clause 10: a scope changes what a caller SEES and nothing about what cowork kills, refuses or grants. Forging `COWORK_ROOT_ID` moves a caller's own view and buys nothing else, exactly as clause 8 already says of every attribution field.

6. **A record whose lineage cowork cannot establish is neither claimed by a session nor hidden from one.** Records written before lineage existed carry no root. Under `session` they come back tagged `filter-membership: unknown` naming `scope`, on the three-valued rule the filtering design already uses: dropping such a row would state it is somebody else's work and returning it plainly would state it is yours, and [ADR 001](001-define-coworks-evidence-and-truth-model.md) clause 7 forbids stating what was not established. A damaged record answers the same way, for the same reason.

7. **`global` is byte-for-byte the listing that shipped.** It restricts nothing, so it takes the unfiltered traversal: no progress line, no filtering vocabulary, nothing for an existing consumer to trip on. `session` is a narrowing and reads as one, carrying `advanced-this-page` like every other narrowed page.

8. **A continuation resumes only the scope it was minted under.** The scope travels inside the filter fingerprint the cursor already carries, so a `session` cursor presented under `global` is `cursorInvalid` and so is the reverse, and a `session` cursor minted under one host session is refused by another. Silently widening or narrowing a traversal mid-flight is the defect the fingerprint exists to catch, and a scope is no different from a needle.

9. **This is a breaking change to the tool contract, and that is accepted.** Every existing caller must name a scope. The alternative — a default, so that old callers keep working — is the decision this record supersedes, and it would buy compatibility by reintroducing exactly the silence it was written to remove.

## Consequences

- A caller hunting one dispatch can stop paging every dispatch on the machine, and a caller recovering from a crash can still reach all of them, in one call, without a flag anyone has to remember exists.
- Every existing `list` call breaks until it names a scope. The refusal says which two words, so the fix is readable from the failure rather than from this record.
- The tool's schema now requires an argument for the first time. `list` remains the one tool callable while holding no identifier; what it now needs is a decision, not a handle.
- Two spellings of the wide view were considered and one was kept, so a reader of clause 7 needs this record to know that `all` is not served.
- A pre-lineage record is visible under both scopes — plainly under `global`, tagged under `session`. A caller reading a tagged row learns something true that a hidden row would not have told it.

## Confirmation

The decision is confirmed when a `list` call carrying no `scope` is refused rather than answered; when `all`, a case variant, a padded spelling and a non-string are each refused by name and return no rows; when work started by a cowork that has since gone is absent from a replacement's `session` and present in its `global`; when two coworks sharing a `COWORK_ROOT_ID` see each other's work under `session` and a third under a different one does not; when a record carrying no lineage comes back from a `session` tagged `unknown` naming `scope`; and when a `global` page with no filters is the unfiltered listing, carrying no progress line.

`AListingMustSayWhichScopeJourney` holds all of it against a real MCP server over stdio, and `DispatchToolTests` pins the schema beside the other eleven tools.

## Provenance

Raised on 2026-08-13 by the decision to narrow a noisy `list`, and shaped by what the narrowing would have cost. The refusal to hide a dead cowork's records is the comment block in `EveryDispatchInTheRootIsListedJourney`, written when three design rounds' scoping was reversed; the route taken is the one [ADR 016](016-fix-the-orchestrator-facing-mcp-tool-contract.md) clause 11 names for a breaking change to a core tool's meaning.
