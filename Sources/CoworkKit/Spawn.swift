/// One worker, as the dispatcher describes it: a command to run, the task it
/// is given, and the directory it may work in. What a real process needs
/// beyond this belongs to whoever performs the spawn.
public struct Spawn: Equatable, Sendable {
    public let command: [String]
    public let task: String
    /// `nil` is unconfined — a deliberate grant, never a missing one.
    public let workspace: ResolvedWorkspace?

    public init(command: [String], task: String, workspace: ResolvedWorkspace? = nil) {
        self.command = command
        self.task = task
        self.workspace = workspace
    }
}
