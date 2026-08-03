import CoworkKit
import Foundation

/// Records what the dispatcher asked for instead of performing it. A dispatch
/// test's subject is the decision, so the spawn is where the test stops.
final class SpawnerSpy: Spawner, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotStart }

    /// One run as the dispatcher asked for it: what to invoke, and where it
    /// was allowed to do it.
    struct Run: Equatable {
        let invocation: Invocation
        let workspace: ResolvedWorkspace?
        /// The ceiling the dispatcher handed down. Recorded because "which
        /// deadline did this dispatch actually get" is a decision the
        /// dispatcher makes, and a spy that dropped it could not tell a
        /// configured bound from the standing default.
        let bound: ExecutionBound
        /// Which dispatch the worker was marked as. Recorded because a mark
        /// that named the wrong dispatch would send a later search after the
        /// wrong processes (ADR 022 clause 7).
        let mark: DispatchID?
    }

    private let lock = NSLock()
    private var recorded: [Run] = []
    private let refuses: Bool
    /// What the spy reports every run produced. A dispatch test that cares how
    /// a run ended sets this; one that only cares that it started ignores it.
    private let produces: CompletedRun

    init(refuses: Bool = false,
         produces: CompletedRun = CompletedRun(exitStatus: 0,
                                               standardOutput: Transcript(text: ""))) {
        self.refuses = refuses
        self.produces = produces
    }

    var spawns: [Run] {
        lock.withLock { recorded }
    }

    @discardableResult
    func run(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
             within bound: ExecutionBound, markedAs dispatch: DispatchID?,
             offering channel: DeclarationChannel?) throws -> CompletedRun {
        if refuses { throw Fault.cannotStart }
        lock.withLock {
            recorded.append(Run(invocation: invocation, workspace: workspace,
                                bound: bound, mark: dispatch))
        }
        return produces
    }
}
