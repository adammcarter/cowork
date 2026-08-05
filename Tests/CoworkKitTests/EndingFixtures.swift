import CoworkKit

// The endings the unit fixtures claim, in one place.
//
// Shared rather than written out at each site for the reason `ListedRows` gives
// one target over: every one of these spells a CAUSE, and two spellings would be
// two tests able to disagree about what a cancellation was.
//
// They exist at all because a bare `cancelled` record stopped being writable.
// The word has never meant only "somebody asked for it" — owner loss and
// shutdown reach it too — so the closed cause is what stops it reading that
// way, and the store's decoder refuses a record that carries the state without
// it. A fixture that claimed a bare ending was describing a record cowork can no
// longer produce.
//
// One name per cause and never a blanket value: a fixture about a shutdown that
// claimed `caller_requested` would be quietly asserting the wrong thing, which
// is the exact failure this rule exists to prevent.

/// A caller asked for this dispatch to stop. The ordinary `cancel` path, and
/// what nearly every claim fixture is standing in for.
let callerCancelled = Verdict(state: .cancelled, diagnostics: ["cancelled.requested"],
                              strength: .exitCodeOnly,
                              cause: .cancelled(.callerRequested))

/// A measured bound was exceeded, and it says which. `total` is the ceiling a
/// dispatch runs under whether or not it is holding a conversation, and it
/// carries no phase — a phase belongs to the per-turn limit and to nothing
/// else, which is what settles input delivery as part of one bound rather than
/// a fourth deadline wearing the same name.
let ranOutOfTime = Verdict(state: .timedOut, diagnostics: ["deadline"],
                           strength: .exitCodeOnly,
                           cause: .timedOut(limit: .total, phase: nil))
