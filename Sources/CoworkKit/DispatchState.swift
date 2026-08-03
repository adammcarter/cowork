/// Where a dispatch has got to. The set is the one the build being replaced
/// arrived at, kept whole because each case was paid for: they are the endings
/// a real dispatch actually has, not the two a happy path needs.
///
/// Not every case is reachable yet. `cancelled`, `timedOut`, `needsInput` and
/// `blocked` need machinery this rewrite has not built — they are named here so
/// nothing later has to widen the type, and so a `switch` is honest about what
/// it is not handling.
public enum DispatchState: String, Codable, Sendable, CaseIterable {
    /// The durable record exists and nothing has been handed the task yet
    /// (ADR 018 clause 1). Its own state rather than an early `running`,
    /// because a crash here and a crash mid-run want opposite responses: one
    /// is safe to retry, the other may already have done half the work.
    case queued
    case running
    case succeeded
    case failed
    case cancelled
    case timedOut = "timed_out"
    case needsInput = "needs_input"
    case blocked

    /// Whether this state may end as `ending` (ADR 018 clause 1's graph).
    ///
    /// The graph is not "any non-terminal state to any terminal one". A dispatch
    /// that has been written down and handed to nobody cannot have *succeeded* —
    /// success means a worker ran and finished cleanly, and none did. Nor can it
    /// need input or be blocked: those are reached only by a worker declaring
    /// them, and there is no worker. What it CAN do is fail, be cancelled, or
    /// run out of time, because those can happen to a dispatch nothing started.
    func canEnd(as ending: DispatchState) -> Bool {
        guard ending.isTerminal, !isTerminal else { return false }
        switch self {
        case .queued: return [.failed, .cancelled, .timedOut].contains(ending)
        case .running: return true
        default: return true
        }
    }

    /// True once the ending is committed and cannot change (ADR 018).
    public var isTerminal: Bool {
        switch self {
        case .queued, .running: false
        case .succeeded, .failed, .cancelled, .timedOut, .needsInput, .blocked: true
        }
    }
}
