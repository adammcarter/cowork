Capture-lane integration boundary (not applied)

Ledger provides `OutputStoring.recordRedactions(_:for:of:)`, accepting an absolute, nondecreasing per-stream count. FileOutputStore persists it and refuses negative, overflow, decrease and post-seal updates. CapturedOutput and wire OutputPage carry the count to OutputAnswer.

The attached patch illustrates the capture-side changes needed to supply actual counters. It is unapplied because Capture/ is explicitly assigned to the other lane. It needs that lane's review for multi-turn accounting: when capture resets on a per-process turn, Run must retain a cumulative base; the absolute count must never decrease. Count raw-fallback redactions only under the intended attestation definition (all redaction work versus published stream replacements), and persist stderr-only/empty-final-buffer counts before settlement. The patch is a handoff sketch, not verified implementation evidence.

No redaction-count parity claim is made until this integration is applied and tested against split secrets, independent streams, decoded answers, fallback and resumed turns.
