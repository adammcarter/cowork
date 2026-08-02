/// What cowork durably knows about a dispatch the moment it accepts one. It
/// exists before the identifier is returned and before anything is spawned, so
/// a crash in that window leaves a record to reconcile rather than work nobody
/// can account for (ADR 021).
public struct DispatchRecord: Equatable, Sendable {
    public let id: DispatchID
    public let backend: String
    public let task: String
    /// `nil` is unconfined — recorded as a choice, never as an absence.
    public let workspace: ResolvedWorkspace?

    public init(id: DispatchID, backend: String, task: String, workspace: ResolvedWorkspace?) {
        self.id = id
        self.backend = backend
        self.task = task
        self.workspace = workspace
    }
}
