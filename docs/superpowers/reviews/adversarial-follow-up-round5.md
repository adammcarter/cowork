# Adversarial Findings

## Summary
**Verdict: NO-BUILD.** The laundering path is closed for acknowledged descendants, and the effective-invocation fingerprint fix is sound. One load-bearing defect remains: the new provenance bit has no trustworthy root—“never crossed an acknowledged change” is treated as equivalent to “this exact issuer fingerprint has a proven continuation witness,” which is false for a fresh dispatch under a new/unmeasured backend fingerprint.

## Findings

### 1. Fresh handles under an unmeasured fingerprint are incorrectly born witnessable
- **Severity:** Critical
- **Type:** invariant violation
- **Trigger / Repro:** Measure and establish the same-handle witness under backend fingerprint `A`. Later change the backend to a new fingerprint `B`—for example by upgrading the executable content or changing the now-fingerprinted invocation shape. Do **not** cross an acknowledged follow-up transition; instead start an ordinary fresh `dispatch` under `B`, which returns handle `K`. Under the new rule, `K` is witnessable because its history has “never crossed an acknowledged change.” Now call `follow_up` on that fresh B dispatch while B remains unchanged. If B returns `K` without actually resuming—something the design has never ruled out for fingerprint B—the generic `fingerprint unchanged + handle matches` rule can write `follow_up.continued`.
- **Why it breaks:** **Confirmed design defect, not a preference.** Round 4 correctly established that witness semantics belong to an exact issuer shape and cannot be inherited merely because a caller acknowledged a change. Round 5 fixes propagation by carrying a permanent “tainted after acknowledged change” bit on descendants. But the bit encodes only **absence of a known disqualifier**. It does not encode the positive fact the verdict needs: that this exact effective issuer fingerprint has an established witness contract. A fresh dispatch under B has crossed no acknowledgement at all, so the rule marks its handle witnessable even though B may never have been measured. This recreates the same false `continued` claim without laundering through an acknowledged chain.
- **Suggested guard:** Make witness provenance **positive**, not merely “untainted.” A continuation handle should carry something like `witness_contract = proven(<exact effective issuer fingerprint / contract id>) | unproven`. Fresh handles default to `unproven` unless the exact issuer fingerprint is registered as having an established same-handle witness contract. A follow-up may construct `continued` only when (1) the predecessor handle carries a proven witness contract, (2) the current effective issuer fingerprint exactly matches that contract, (3) no acknowledged change has invalidated the chain, and (4) the returned handle matches. An acknowledged transition produces an unproven handle and descendants remain unproven, as Round 5 already requires. A fresh dispatch after an executable/configuration change also produces an unproven handle until that exact fingerprint is independently proven. The first red test should therefore be: `A` is proven; switch to unproven `B`; start a **fresh** B dispatch returning `K`; follow up under unchanged B and have B return `K`; assert that `continued` is unconstructable.

## Survived
The Round-4 laundering finding is closed **for chains that actually cross an acknowledged change**. Carrying the ineligibility state on the returned handle and inheriting it forever prevents `A → acknowledged B → unchanged B` from regaining witness authority merely through stability.

The effective-invocation fingerprint correction also survives. The fingerprint now includes base `args`, `task_delivery`, configured `env`, `workspace_args`, `resume_args`, `continuation_field`, executable identity, credential commitment and backend identity, and the design derives it from the same immutable invocation snapshot used to launch. That closes the previously identified `MODE=resume` / `MODE=echo` class of drift.

The narrowed executable-descriptor claim remains acceptable on the supplied v1 boundary. The design now states only that the same file object is digested and executed, explicitly disclaims byte immutability, and places concurrent same-uid in-place mutation outside v1 rather than pretending the mechanism prevents it.

The measured negative still closes the original dead-handle converse for the measured production Claude fingerprint/shape: the failed resume produces no completion object and therefore cannot accidentally satisfy the same-handle comparison.

## Confidence & Gaps
This verdict turns on the literal Round-5 rule: “a handle issued under a fingerprint that has never crossed an acknowledged change → witnessable.” If the intended implementation has an **additional positive registry** saying which exact fingerprints have independently earned the witness theorem, that requirement is missing from the supplied design; adding it closes this finding.

I found no second load-bearing defect worth taking back to the user for this first bite. Once witnessability is rooted in positive per-fingerprint proof rather than absence of acknowledgement history, the design has survived the five-round attack surface presented here.
