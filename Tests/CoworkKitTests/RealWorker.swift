import CoworkKit
import Foundation

/// Run one real worker from start to reap, the way a dispatch does.
///
/// The guardian is what performs a run now, so every test whose subject is an
/// actual child comes through here rather than assembling the same three pieces
/// each time. The ceiling is deliberately left with the guardian — nothing
/// cedes it — so a bounded run still ends at its own deadline, which is what
/// these tests are asking about.
func runWorker(_ invocation: Invocation, in workspace: ResolvedWorkspace? = nil,
                within bound: ExecutionBound = .unbounded,
                markedAs mark: DispatchID? = nil) async throws -> CompletedRun {
    let guardian = Guardian(invocation: invocation, workspace: workspace, bound: bound,
                            mark: mark, channel: nil,
                            control: RealProcessControl(), events: RealProcessEventSource())
    try await guardian.start()
    return await guardian.settled()
}
