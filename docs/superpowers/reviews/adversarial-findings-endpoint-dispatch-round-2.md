# Adversarial Findings

## Summary
**NO-BUILD.** The declined `finish_reason: stop → succeeded, finish_reason_only` finding does not survive the supplied CLI precedent: under cowork's paired state/strength semantics, the endpoint rule is the same deliberately weak operational-success rule. The most dangerous remaining break is that the written acceptance gate can promote an unsupported tool continuation to `succeeded` when the payload carries tool calls but labels itself `finish_reason: stop`.

## Findings

### 1. An unsupported tool continuation can masquerade as a completed answer
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Return a response that clears the written checks but carries a tool request under a misleading finish reason:

  ```json
  {
    "choices": [
      {
        "message": {
          "role": "assistant",
          "content": null,
          "tool_calls": [
            {
              "id": "call_1",
              "type": "function",
              "function": { "name": "write_file", "arguments": "{}" }
            }
          ]
        },
        "finish_reason": "stop"
      }
    ]
  }
  ```

  Use HTTP 200, no redirect, and exactly one choice. A legacy `message.function_call` with `finish_reason: "stop"` is the same repro.
- **Why it breaks:** The acceptance order requires a dialect-shaped body, exactly one choice, an assistant message, and then delegates the verdict to the finish reason (`2026-08-06-endpoint-dispatch-design.md:73-90`). The explicit exclusion rejects a *`tool_calls` finish*, not a tool-call payload regardless of finish reason (`:162-167`). The payload above is a normal completion-shaped object, has one assistant message, and says `stop`, so an implementation faithful to the written order may return `succeeded, finish_reason_only` even though the only substantive result is a continuation cowork has neither authority nor state to execute. This is a confirmed defect in the written contract, not a preference. It does not reopen the general objection that a plain-text answer may semantically fail the user's task; it exploits an internally unrepresentable response kind.
- **Suggested guard:** Replace “validated protocol finish” with a private `ValidatedPlainTextCompletion` (the public `Verdict.Strength` need not expand). For this slice it must prove, across the whole selected choice: `role == assistant`; no `tool_calls`; no legacy `function_call`; no other unsupported continuation payload; and content is in the one text form the transcript can represent. Only then may `finish_reason: stop` map to success. Add red tests for `tool_calls + stop`, `function_call + stop`, `text + tool_calls + stop`, and a top-level error object coexisting with a completion.

### 2. The contract treats every 2xx status as eligible proof of a synchronous completion
- **Severity:** High
- **Type:** wrong result
- **Trigger / Repro:** Return HTTP `202 Accepted` with a body that otherwise satisfies the completion checks:

  ```json
  {
    "choices": [
      {
        "message": { "role": "assistant", "content": "queued" },
        "finish_reason": "stop"
      }
    ]
  }
  ```

  The same boundary error can be probed with `201`, `206`, or `207` and a valid-looking body.
- **Why it breaks:** Step 3 rejects only a status *outside* 2xx, after which the body can be decoded and `stop` promoted to success (`2026-08-06-endpoint-dispatch-design.md:75-90`). This slice promises one synchronous bounded answer and deliberately stores no continuation handle (`:9-15`, `:168-170`). A `202` establishes acceptance for processing, not completion of that processing; cowork therefore cannot honestly turn it into a completed dispatch merely because the body is completion-shaped. The supplied spike establishes the 200 path only; it supplies no basis for widening the dialect's success status to the whole 2xx class. This is a design defect, not a preference.
- **Suggested guard:** Make the success-status set part of the dialect and exact. For this first OpenAI-compatible synchronous completion slice, require HTTP `200`; every other status, including other 2xx statuses, fails before completion decoding. Add table tests with valid-looking completion bodies under `201`, `202`, `206`, and `207` and assert that none can produce `succeeded`.

### 3. A transport fault does not establish that no response was observed
- **Severity:** High
- **Type:** invariant violation
- **Trigger / Repro:** Have the endpoint send response headers and at least one bounded body chunk, then terminate the connection before the response body settles. For example: send `HTTP 200`, deliver the prefix of a completion JSON document, then reset the connection.
- **Why it breaks:** The design says a transport fault means “no response exists to judge” and places that case before all response handling (`2026-08-06-endpoint-dispatch-design.md:75-83`). Its ingress rule simultaneously requires counting delivered bytes *as they arrive* (`:144-155`), so the contract already admits observation before settlement. In the repro, cowork has established an HTTP response status and partial body bytes, plus a later transport failure. Treating those as mutually exclusive either makes the record falsely say no response existed or discards evidence cowork actually observed. Returning `failed` is correct; claiming absence and losing the partial response are not. This is a design defect, not a preference.
- **Suggested guard:** Model transport settlement as capable of carrying partial observations. At minimum distinguish `transport_no_response(code)` from `transport_interrupted_response(code, status, boundedPartialBody, complete: false)`. Never decode the incomplete body as a completion, but retain the status and bounded partial bytes with an explicit incompleteness marker. Add a stub test that writes headers and one chunk, then resets, and assert: terminal state `failed`; transport diagnostic present; observed status retained; partial body retained/truncated under the existing bounds; no claim that no response existed.

## Survived
- **The declined core finding does not survive.** The new evidence establishes that cowork already uses the pair `succeeded + exit_code_only` for a CLI's zero exit status while expressly disclaiming proof that the task worked (`FOLLOW_UP.md:11-20`; revised design `:31-46`). A plain-text endpoint response with `finish_reason: stop` is not materially different on that axis: both are weak backend conventions for an operationally normal ending, and either worker may say “I could not complete this” while producing that convention. Without evidence that cowork's public contract defines bare `state == succeeded` as independently proven task accomplishment, rejecting the endpoint mapping alone would be inconsistent.
- **An eight-member public evidence sum plus a separate epistemic axis is not justified by the supplied first-bite requirements.** The explicit channel-family interpretation explains why a deadline can carry `exit_code_only` without an observed exit code and why an endpoint-local or transport ending can carry `finish_reason_only` without an observed finish reason (`FOLLOW_UP.md:20-22`; revised design `:48-51`). Exact facts can remain mandatory diagnostics. The necessary additional type is smaller and private: a closed endpoint-judgement/validated-completion type that prevents contradictory payloads and preserves partial observations. The public three-case strength vocabulary can remain.
- **The revised rejection order withstands the original `HTTP 200 + finish_reason: length` attack.** A non-2xx body cannot be decoded as success, one-choice and assistant-message cardinality are explicit, and `length` maps to failure (`2026-08-06-endpoint-dispatch-design.md:53-63`, `:73-90`).
- **The cancellation claim is now honest at the stated level.** It distinguishes cowork stopping its wait from proof that the remote provider stopped, and it fixes the winner once rather than allowing a late response to overwrite the terminal claim (`:92-102`).
- **The credential disclosure boundary is now correctly placed.** Resolution happens once, the exact resolved value is used, and refusal occurs before any network task can transmit the task body; constructing an in-memory request is no longer falsely treated as disclosure (`:104-120`).
- **The ingress ceiling now addresses the prior memory-bound gap.** It is distinct from retention, counts delivered post-decompression body bytes, covers error bodies, and prevents an oversized body from reaching the JSON decoder (`:138-160`).

## Confidence & Gaps
The findings above are contract-level: each follows from an input that the written acceptance rules either permit or misclassify. The actual endpoint response types, JSON decoder, URLSession delegate/receive path, registry terminal-claim code, and sealing sequence were not supplied. Those files could show that the implementation is stricter than the design—for example, already rejecting any `tool_calls` field or retaining partial responses—but that would mean the contract must be amended to require the behavior rather than leaving it accidental.

The conclusion that `finish_reason_only` is acceptable as a worker-kind channel family relies on the semantics supplied in this round. The public serialization and API documentation for `Verdict.Strength` were not supplied. If callers are currently told that `strength` identifies the evidence actually observed for that individual ending, then attaching `finish_reason_only` to a deadline or pre-response transport fault would again be a false statement and the vocabulary would need a smaller correction; no eight-member sum is required to fix that.
