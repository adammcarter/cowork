/// Everything a verdict is entitled to weigh about how a process ended, and
/// nothing a worker wrote.
///
/// Round 4 checked the algorithm and it held: the verdict is decided from the
/// deadline, the declaration, the signal and the exit status, and never from
/// the transcripts. Round 5 made the sharper point — `CompletedRun` still HANDS
/// the transcripts to verdict construction, so today's behaviour is not
/// tomorrow's guarantee, and a documentation table cannot stop a future backend
/// introducing the dependency.
///
/// This type is the guarantee instead. A rule that receives one of these cannot
/// come to depend on retained bytes, because there are none in it to depend on
/// — which is what makes "changing or deleting every retained byte cannot
/// change a verdict" a property of the shape rather than of the current
/// implementation.
public struct ProcessEndingEvidence: Equatable, Sendable {
    /// The child's exit status. A process killed by a signal reports the
    /// signal, not zero — see `terminatedBySignal`.
    public let exitStatus: Int32
    /// True when the child was killed rather than exiting on its own.
    public let terminatedBySignal: Bool
    /// True when cowork stopped this worker because its total deadline passed,
    /// rather than the worker ending on its own account.
    ///
    /// Separate from `terminatedBySignal` because a worker killed by something
    /// else is not a timeout, and a report that conflated them would name the
    /// wrong cause. This is the supervisor's own provenance: only cowork can
    /// know it, and nothing readable off the process says it.
    public let reachedDeadline: Bool

    public init(exitStatus: Int32, terminatedBySignal: Bool = false,
                reachedDeadline: Bool = false) {
        self.exitStatus = exitStatus
        self.terminatedBySignal = terminatedBySignal
        self.reachedDeadline = reachedDeadline
    }
}

public extension CompletedRun {
    /// The ending facts of this run, and only those.
    ///
    /// **The one place a run becomes evidence.** It is a projection and it
    /// throws the transcripts away at the boundary rather than passing them
    /// along, so every rule downstream is working from a value that never held
    /// them. Kept here, beside the type that has no bytes, rather than inside
    /// `CompletedRun`: what this narrowing is FOR is the firewall, and it reads
    /// as an accessor from the other side.
    var ending: ProcessEndingEvidence {
        ProcessEndingEvidence(exitStatus: exitStatus, terminatedBySignal: terminatedBySignal,
                              reachedDeadline: reachedDeadline)
    }
}
