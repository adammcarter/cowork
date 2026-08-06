# Adversarial Findings

## Summary
**BUILD.** I found no remaining load-bearing design defect that lets cowork promote unvalidated endpoint material into a verdict or silently discard evidence the contract requires it to retain. The highest-risk implementation seam is keeping the terminal verdict claim separate from response settlement and transcript sealing, so cancellation or a deadline can win once while later-arriving response evidence is still captured beneath that ending.

## Findings
None

## Survived

- **The declined `finish_reason: stop → succeeded` finding does not survive the added evidence.** The design does not claim that the requested task was semantically accomplished; it applies cowork's existing weak operational-verdict rule and exposes the weakness through `finish_reason_only`, directly parallel to `exit_code_only`. A response saying “I could not complete the task” can therefore produce `succeeded`, but no more falsely than a CLI worker that writes the same sentence and exits zero. Introducing a stricter endpoint-only state rule would make worker kind, rather than evidence strength, decide the answer. (`2026-08-06-endpoint-dispatch-design(2).md`:31–51.)

- **A completion-shaped error cannot bypass transport or HTTP classification.** A transport fault wins first and retains any status or partial body already observed; a redirect is refused; and every status other than exactly 200 fails before the body is considered as a completion. A 202, 401, 500, or connection that ends in error therefore cannot borrow a valid-looking `choices` payload to become success. (Lines 76–93.)

- **`finish_reason` can no longer launder an unsupported continuation into success.** Exactly one choice is required, and that choice must be a plain assistant text message. A response carrying `tool_calls` or legacy `function_call` fails at the message-shape boundary even when it labels itself `finish_reason: "stop"`. Only the private validated-completion type produced by steps 4–6 can reach verdict construction. (Lines 94–107.)

- **Cancellation and deadline races now preserve both truths.** The terminal arbiter chooses one ending once, while the record claims only that cowork stopped waiting—not that the remote provider stopped generating, billing, or logging. A response arriving after that claim remains evidence beneath the chosen ending and cannot promote itself over it. (Lines 109–119.)

- **The credential check no longer contains a disclosure TOCTOU.** The credential is resolved once at admission, the exact resolved value is used, and no network task may transmit the task body before that resolution succeeds. Request construction in memory is correctly excluded from the disclosure boundary. (Lines 121–137.)

- **The response limit now protects ingress rather than merely storage.** Delivered bytes are counted as they arrive, including error bodies and post-decompression data; crossing the limit cancels the request before an unbounded body reaches the decoder. Retention truncation remains a separate, explicitly reported operation. (Lines 155–177.)

## Confidence & Gaps

No relay implementation, receive delegate, terminal-claim code, or sealing code was supplied, so this is a **BUILD verdict for the written design**, not an implementation sign-off.

The one thing to watch when the code lands is the boundary between **terminal claim** and **transcript settlement**. The design simultaneously requires an immutable sealed generation, a once-only winning ending, and retention of a response that arrives after cancellation or deadline (`2026-08-06-endpoint-dispatch-design(2).md`:13–15, 116–119). The implementation must not seal or tear down evidence capture merely because the terminal state was claimed. The decisive race test is:

1. Start an endpoint dispatch and deliver a status plus an initial body fragment.
2. Make cancellation or the deadline win the terminal claim.
3. Deliver the remaining response bytes and a valid `finish_reason: "stop"` before network settlement completes.
4. Assert that the terminal state remains the original cancellation or timeout, the bounded late status/body evidence is present, the late completion is not promoted, and the generation seals exactly once only after the receive path has settled.

That is the point where all of the written rules can remain individually present in code while their composition is still wrong.
