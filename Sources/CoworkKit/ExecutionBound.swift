/// How long a dispatch may run before cowork stops it, where a row asked for a
/// limit at all.
///
/// Only the total ceiling for now, and deliberately so. ADR 019 names six
/// bounds, but clause 3 says an idle limit belongs only to protocols where
/// silence is meaningful — a raw one-shot CLI is silent by design, so an idle
/// number here would be a liveness signal cowork cannot actually observe. Turn,
/// input-wait and tool-turn bounds measure things this build has no interactive
/// or endpoint transport to measure. They arrive with the transports that make
/// them observable; inventing them now would mean six configurable numbers of
/// which five do nothing.
public struct ExecutionBound: Equatable, Sendable {
    /// Total wall time since the worker started, or `nil` where the row asked
    /// for no ceiling — which is what a row that says nothing asks for.
    ///
    /// **Absent, never merely large.** A ceiling cowork invents is a limit
    /// nobody chose, and the work it stops is real work that was still going: an
    /// agent three hours into a task is not a runaway. `nil` is what makes
    /// `timed_out` unreachable for such a dispatch rather than merely distant —
    /// a big number would still eventually produce a verdict off a bound nobody
    /// wrote down.
    public let total: Duration?

    /// How long a worker gets between being asked to stop and being made to
    /// (ADR 022 clause 6). Bounded, because a worker that traps the asking and
    /// does nothing must not thereby become unkillable — the ceiling would mean
    /// nothing if declining to stop were an option.
    ///
    /// This one keeps its default, and the difference is not an inconsistency.
    /// A grace window is not a bound on work: it opens only once somebody has
    /// already decided the run is over, and it bounds cowork's own politeness
    /// rather than the worker's time.
    public let grace: Duration

    public init(total: Duration? = nil, grace: Duration = .seconds(2)) {
        self.total = total
        self.grace = grace
    }

    /// What a dispatch gets when nothing said otherwise: no time ceiling.
    ///
    /// It used to be an hour, justified by "the dispatch call blocks and an
    /// unbounded worker takes the caller with it". That reason is gone —
    /// `dispatch` answers immediately with a `next: wait` hint and the worker
    /// runs on, so nothing is held by a worker that takes its time. What the
    /// hour actually did was stop long work at sixty minutes on nobody's
    /// authority. A ceiling is now `timeout_seconds` on the row, and only that.
    public static let unbounded = ExecutionBound()
}
