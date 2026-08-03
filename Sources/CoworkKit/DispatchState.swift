/// Where a dispatch has got to. The set is the one the build being replaced
/// arrived at, kept whole because each case was paid for: they are the endings
/// a real dispatch actually has, not the two a happy path needs.
///
/// Not every case is reachable yet. `cancelled`, `timedOut`, `needsInput` and
/// `blocked` need machinery this rewrite has not built — they are named here so
/// nothing later has to widen the type, and so a `switch` is honest about what
/// it is not handling.
public enum DispatchState: String, Codable, Sendable, CaseIterable {
    case running
    case succeeded
    case failed
    case cancelled
    case timedOut = "timed_out"
    case needsInput = "needs_input"
    case blocked

    /// True once the ending is committed and cannot change (ADR 018).
    public var isTerminal: Bool {
        switch self {
        case .running: false
        case .succeeded, .failed, .cancelled, .timedOut, .needsInput, .blocked: true
        }
    }
}
