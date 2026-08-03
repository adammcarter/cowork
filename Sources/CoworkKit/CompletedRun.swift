/// What a finished child process produced: how it ended, and what it said.
///
/// It judges nothing. Turning an exit status into a verdict is a decision with
/// its own rules and its own home, and this type deliberately cannot make it —
/// a worker that declares an error while exiting zero has failed, and no type
/// that only knows the number can tell.
///
/// stdout and stderr are kept apart because ADR 020 clause 2 says a CLI's
/// channels are captured separately rather than flattened into one invented
/// transcript.
public struct CompletedRun: Equatable, Sendable {
    /// The child's exit status. A process killed by a signal reports the
    /// signal, not zero — see `terminatedBySignal`.
    public let exitStatus: Int32
    public let standardOutput: Transcript
    public let standardError: Transcript
    /// True when the child was killed rather than exiting on its own.
    public let terminatedBySignal: Bool
    /// True when cowork stopped this worker because its total deadline passed,
    /// rather than the worker ending on its own account. Separate from
    /// `terminatedBySignal` because a worker killed by something else is not a
    /// timeout, and a report that conflated them would name the wrong cause.
    public let reachedDeadline: Bool

    public init(
        exitStatus: Int32,
        standardOutput: Transcript,
        standardError: Transcript = Transcript(text: ""),
        terminatedBySignal: Bool = false,
        reachedDeadline: Bool = false
    ) {
        self.reachedDeadline = reachedDeadline
        self.exitStatus = exitStatus
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.terminatedBySignal = terminatedBySignal
    }
}
