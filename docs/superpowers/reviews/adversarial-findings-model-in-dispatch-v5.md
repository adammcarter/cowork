# Adversarial Findings

## Summary
**No — v5 is not buildable yet.** One blocker remains: for legacy slash-bearing records with no persisted route, “exactly one candidate exists today” still does not establish which backend actually ran when the record was written, so follow-up can still silently cross from exact CLI to provider or vice versa.

## Findings

### 1. “Exactly one candidate today” is still reconstruction, not evidence
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Under a pre-slice build:
  1. Configure `[cli."zen/big-pickle"]` and no `[provider.zen]`.
  2. Dispatch `zen/big-pickle`; exact CLI wins and an old-version record is persisted with no route field.
  3. Delete `[cli."zen/big-pickle"]`.
  4. Add `[provider.zen]`.
  5. Upgrade to v5 and call `follow_up` on the old record.

  v5's legacy table now sees exactly one candidate today — the provider — and resolves the historical record to it. The mirror case also breaks: historical provider, provider later removed, same-named exact CLI row later added.
- **Why it breaks:** Round 4 established the key rule correctly: **the version proves which grammar existed, not which configuration did**. v5 then violates that rule one paragraph later by treating a single present-day candidate as evidence of the historical candidate. A candidate being unique *now* proves only that today's configuration is unambiguous; it says nothing about which row/provider existed when the old record was written.

  This is the same silent-retarget class that caused route persistence to be added in the first place. Calling it a pre-existing shipped hazard does not make the reconstruction established. The target's oldest invariant is stronger than “do not widen known hazards”: cowork never states what it has not established.

  The acceptance criteria make this especially easy to miss. They test the ambiguous **both-candidates-now** case, but not the temporal **candidate replacement** case. A plausible suite can therefore pass while the dangerous branch remains wrong.
- **Suggested guard:** If no other immutable old-record field identifies the historical transport, then an old record with:
  - **no slash** may be recovered as exact CLI, because historical provider/model syntax was impossible;
  - **a slash** must be treated as route-unknown and refused for follow-up, regardless of whether zero, one, or two candidates exist today.

  If the shipped record already contains some immutable discriminator that distinguishes old provider launches from old CLI launches, use that instead; the supplied evidence does not show one.

  The single test I would put first is temporal, not static:
  ```text
  old exact CLI record
      → delete exact row
      → add matching provider
      → upgrade
      → follow_up MUST NOT launch provider
  ```
  Add the mirror:
  ```text
  old provider record
      → delete provider
      → add matching exact CLI row
      → upgrade
      → follow_up MUST NOT launch CLI
  ```
  These are the behaviours most likely to be omitted while a seemingly thorough suite still passes.

## Survived
- `model_args` is now a coherent declaration surface. Keeping `{model}` meaningful only inside a new, dedicated array avoids the legacy literal-token namespace bug without adding an escape grammar.
- The append-only placement decision is proportionate for this slice. The supplied evidence measures OpenCode with the flag after its positional task, Codex carries the task on stdin, and Grok already carries task text as a flag value. Given the explicit acceptance criterion to drive every collapsed real binary, I do not see a reason to add a general placement mechanism in this build.
- Refusing `model_args` together with a session block is not over-built on the supplied evidence. The session path has no row argv grammar, every target row for this slice is one-shot, and accepting the combination would claim a model could be delivered where the architecture has nowhere to deliver it.
- The load-time provider/model-aware-CLI collision refusal is still worth its cost. Renaming one row recovers the legitimate configuration, while precedence would silently choose between two complete claimants.
- The `model_args`-without-`{model}` load refusal is also proportionate. It catches a declarative capability that cannot actually consume the value it claims to require.
- `.cliModel(row:model:)` is justified rather than safety accretion. It preserves the profile system's transport distinction and prevents an endpoint permission from becoming process-spawn permission after configuration changes.
- The strict per-model profile rule costs maintenance for profiled projects, but that cost is the existing explicit-profile contract rather than a new accidental restriction. Unprofiled projects remain unaffected.
- The current-version missing-route refusal is appropriately fail-closed: at a schema version that requires route identity, absence is damage, not history.
- I do **not** see an over-built refusal in v5 that buys less safety than the user value it removes. The session refusal is the closest candidate, but for this slice it removes no target capability and prevents an unimplemented launch grammar from being implied.

## Confidence & Gaps
The remaining blocker is high-confidence from v5's own legacy-resolution table and does not require repository access. The only evidence that could overturn it is an immutable field already present in pre-slice records that distinguishes historical CLI launches from provider launches; that field is not described in the supplied files.

The **single behaviour I would most expect an implementation to get wrong while passing a plausible test suite** is legacy follow-up after a transport swap. A normal suite will test “old exact row still present,” “old provider still present,” “both candidates present → refuse,” and “neither present → refuse.” All four can pass while the replacement case silently retargets. That temporal swap test is the one I would write first.
