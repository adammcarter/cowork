import Foundation

/// The one question every caller-supplied prose asks: **is this usable as
/// instructions?**
///
/// The rule was written at seven sites with no helper, and that is what it
/// bought: a whitespace-only value was found admitted at one of them, and
/// sweeping the pattern turned one defect into six. A rule spelled out seven
/// times is a rule that gets corrected once and stays wrong six times.
///
/// ```
///   THE QUESTION   is this prose usable — does it say anything, and does it fit
///   THE ORDER      BLANK is decided first, then the ceiling
///   THE OWNER      this type. Dispatcher, Standing and Role all ask it, so no
///                  entrance can admit what another refuses
/// ```
///
/// What this deliberately does NOT unify is the ANSWER each site gives. A task,
/// a template and a slot's description fail in different vocabularies —
/// `Dispatcher.Failure.refused`, `StandingProse.Refusal`, `Role.Refused` — and
/// collapsing those would make one caller branch on another's words. The
/// question is shared; the refusal stays local.
///
/// `ExecutableResolution` asks a question that only LOOKS like this one. Its
/// value is a process image PATH rather than prose a caller wrote, and it
/// answers with an `Outcome` rather than a throw, so it is left alone
/// deliberately — a forced merge of things that merely resemble each other is
/// worse than an honest second copy.
enum UsableProse {

    /// Why prose cannot be carried, or that it can.
    ///
    /// `blank` outranks `oversized` because a value that instructs nothing is
    /// refused for instructing nothing whatever its length — and because every
    /// site being replaced already decided it in that order. A refactor that
    /// reordered them would change which refusal a caller is told for a
    /// megabyte of spaces.
    enum Verdict: Equatable, Sendable {
        case usable
        case blank
        case oversized(bytes: Int)
    }

    /// Whether `text` can be carried, and — when a `ceiling` is supplied —
    /// whether it fits.
    ///
    /// Trimmed against `.whitespacesAndNewlines` rather than `.whitespaces`: a
    /// rule set of blank LINES instructs exactly as much as one of spaces, and
    /// a caller who pastes an empty paragraph has supplied no instruction at
    /// all. Passing no `ceiling` means the site genuinely has none — the two
    /// task guards bound nothing — rather than that its bound was forgotten.
    static func judging(_ text: String, ceiling: Int? = nil) -> Verdict {
        // BLANK IS NOT PRESENT. `isEmpty` alone admitted a rule set made of
        // spaces, and the worker was handed a file of whitespace on every turn
        // — instructions that instruct nothing, which is the shape this refusal
        // exists to catch.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .blank
        }
        // Measured in UTF-8 BYTES, because that is what is written to a file and
        // put on the wire; a character count would bound a different thing than
        // the one that overruns.
        let bytes = text.utf8.count
        // `>` against the ceiling — so the bound refuses what is OVER it and
        // nothing else. An off-by-one here silently denies the largest legal
        // payload, which is the failure nobody reports because it looks like
        // the rule working.
        if let ceiling, bytes > ceiling { return .oversized(bytes: bytes) }
        return .usable
    }
}
