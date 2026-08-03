/// How long a dispatch may run before cowork stops it.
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
    /// Total wall time since the worker started. A safety ceiling rather than a
    /// work budget (ADR 019 clause 4): long productive work runs until it, so
    /// it is set high enough that reaching it means something is wrong.
    public let total: Duration

    public init(total: Duration) {
        self.total = total
    }

    /// What a dispatch gets when nothing said otherwise. Every dispatch has a
    /// total ceiling — "unbounded" is not one of the options, because the
    /// dispatch call blocks and an unbounded worker takes the caller with it.
    public static let `default` = ExecutionBound(total: .seconds(3600))
}
