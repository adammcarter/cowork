/// Where a dispatch has got to. The set is the one the build being replaced
/// arrived at, kept whole because each case was paid for: they are the endings
/// a real dispatch actually has, not the two a happy path needs.
///
/// `launching` is the one addition, and it was paid for the same way. It names
/// the window between authorising a launch and knowing what came of it, which
/// neither `queued` nor `running` can describe without stating something untrue
/// (ADR 018 clause 14).
///
/// Not every case is reachable yet. `cancelled`, `timedOut`, `needsInput` and
/// `blocked` need machinery this rewrite has not built — they are named here so
/// nothing later has to widen the type, and so a `switch` is honest about what
/// it is not handling.
//: @use-case:dispatch.lifecycle.the_launch_window_names_uncertainty_rather_than_progress
public enum DispatchState: String, Codable, Sendable, CaseIterable {
    /// The durable record exists and nothing has been handed the task yet
    /// (ADR 018 clause 1). Its own state rather than an early `running`,
    /// because a crash here and a crash mid-run want opposite responses: one
    /// is safe to retry, the other may already have done half the work.
    case queued
    /// A launch has been authorised and its outcome is not yet known
    /// (ADR 018 clause 14). It means launch UNCERTAINTY, never progress: a CLI
    /// worker takes its task in argv, so the task is delivered BY the spawn,
    /// and between authorising one and registering the process there is a
    /// window in which a real process may already hold the task while the
    /// record still says nobody does.
    ///
    /// Its own state because a crash here cannot be resolved by guessing. A
    /// `launching` record may mean nothing was spawned, a worker is running, a
    /// worker has already finished, or the spawn failed, and cowork cannot tell
    /// which from the record — so it preserves the uncertainty rather than
    /// deciding, on no evidence, whether a live process is being left
    /// unmanaged. Widening `running` to cover the window was rejected for the
    /// same reason: `running` would then include periods when no worker exists,
    /// and would be less true for every dispatch that reaches it.
    case launching
    case running
    /// A live interactive dispatch between completed turns (ADR 018 clause 1),
    /// and NOT terminal.
    ///
    /// The distinction it carries is the whole live-session feature:
    /// **`awaiting_input` is a conversation that can still be continued;
    /// `needs_input` is one that cannot.** They both mean "cowork is waiting
    /// for a person", and they differ on the only thing an orchestrator needs
    /// to know — whether replying is possible at all. A build that aliased them
    /// would leave a caller replying into a dispatch that had ended.
    ///
    /// **This used to be spelled as a live PROCESS**, following ADR 018 clauses
    /// 1 and 2 (*"a live worker waiting for `send`"*, *"while the worker
    /// remains alive"*), and it was exactly true while the only driver held one
    /// process open for a whole conversation. `resume-per-turn` runs a
    /// conversation one process per turn with nothing alive between them, and
    /// replying is still possible — the handle is held and the next turn will
    /// run — so the distinction the clauses give as their own reason survives
    /// intact while the mechanism they used to phrase it does not.
    ///
    /// **The ADR's own words have not been amended, and that is the owner's to
    /// do rather than this build's.** It is said here rather than left for
    /// somebody to trip over: when a rule and a mechanism disagree, the two
    /// must at least both be readable.
    ///
    /// Only a SUCCESSFUL interactive turn reaches it (clause 2): a failed turn
    /// ends the dispatch, and the station claims either way — the worker
    /// reports an outcome, it never chooses a destination.
    case awaitingInput = "awaiting_input"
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
    ///
    /// `launching` is named beside `queued` and never folded into the default,
    /// because it reaches exactly the same three endings and for a stronger
    /// reason. Cowork does not know whether a worker exists at all there, so
    /// `succeeded` would attest a clean finish nobody watched, and `needs_input`
    /// and `blocked` would attest a declaration from a worker cowork has not
    /// registered a process for. A launch that was observed to fail still ends
    /// `failed` from here (ADR 018 clause 1).
    func canEnd(as ending: DispatchState) -> Bool {
        guard ending.isTerminal, !isTerminal else { return false }
        switch self {
        case .queued, .launching: return [.failed, .cancelled, .timedOut].contains(ending)
        case .running: return true
        // Every ending an ending can be. A live worker holding an open pipe can
        // be finished, can fail its turn, can be cancelled, and can run out of
        // time on the input-wait bound — reaching none of them would make this
        // state a trap, a record nothing could ever settle.
        case .awaitingInput: return true
        default: return true
        }
    }

    /// True once the ending is committed and cannot change (ADR 018).
    public var isTerminal: Bool {
        switch self {
        case .queued, .launching, .running, .awaitingInput: false
        case .succeeded, .failed, .cancelled, .timedOut, .needsInput, .blocked: true
        }
    }
}
//: @use-case:end dispatch.lifecycle.the_launch_window_names_uncertainty_rather_than_progress
