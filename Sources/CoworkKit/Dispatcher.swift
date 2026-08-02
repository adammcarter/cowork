import Foundation

/// The meaning of `dispatch`: start one dispatch against the explicitly named
/// visible backend, or say honestly why not (ADR 016).
public struct Dispatcher: Sendable {

    /// A dispatch that did not happen is either refused or faulted, and the
    /// difference matters: a refusal is the caller's to correct, a fault is
    /// cowork failing at its own job. Neither is ever an acknowledgement.
    public enum Failure: Error, Equatable, Sendable {

        /// The call was wrong, and nothing was attempted.
        public enum Refusal: Equatable, Sendable {
            case emptyTask
            case noSuchBackend(named: String, configured: [String])
            case unrepresentableArgument
            case unusableWorkspace(because: String)
        }

        /// Cowork could not do its part. The caller did nothing wrong.
        public enum Fault: Equatable, Sendable {
            case persistence(String)
            case spawn(String)
        }

        case refused(Refusal)
        case fault(Fault)

        public var message: String {
            switch self {
            case .refused(.emptyTask):
                "empty task"
            case let .refused(.noSuchBackend(named, configured)):
                "no such backend: \(named). Configured backends: \(configured.joined(separator: ", "))"
            case .refused(.unrepresentableArgument):
                "an argument contains a NUL byte, which argv cannot carry"
            case let .refused(.unusableWorkspace(because)):
                "unusable workspace: \(because)"
            case let .fault(.persistence(detail)):
                "the dispatch could not be recorded: \(detail)"
            case let .fault(.spawn(detail)):
                "the worker could not be started: \(detail)"
            }
        }
    }

    private let configuration: Configuration
    private let records: DispatchRecords
    private let spawner: Spawner
    private let workspaces: Workspaces

    public init(
        configuration: Configuration,
        records: DispatchRecords,
        spawner: Spawner = ProcessSpawner(),
        workspaces: Workspaces = FileSystemWorkspaces()
    ) {
        self.configuration = configuration
        self.records = records
        self.spawner = spawner
        self.workspaces = workspaces
    }

    public func dispatch(
        task: String,
        backend name: String,
        workspace: Workspace,
        interactive: Bool = false
    ) throws(Failure) -> DispatchID {
        // Refusals first: every one of them happens before any side effect.

        // A NUL ends a C string, so an argument carrying one reaches the child
        // truncated — and a truncated executable path is a different program.
        guard !task.contains("\u{0}"), !name.contains("\u{0}") else {
            throw .refused(.unrepresentableArgument)
        }
        guard !task.isEmpty else {
            throw .refused(.emptyTask)
        }
        guard let backend = configuration.backends[name] else {
            throw .refused(.noSuchBackend(named: name,
                                          configured: configuration.backends.keys.sorted()))
        }
        // Resolved before the task is disclosed to anything: an unusable grant
        // ends the dispatch rather than handing out authority nobody checked.
        let granted: ResolvedWorkspace?
        do {
            granted = try workspaces.resolve(workspace)
        } catch {
            throw .refused(.unusableWorkspace(because: "\(error)"))
        }

        // Then the record, before the identifier is returned and before
        // anything is spawned.
        let id = DispatchID()
        do {
            try records.write(DispatchRecord(id: id, backend: name, task: task, workspace: granted))
        } catch {
            throw .fault(.persistence("\(error)"))
        }

        do {
            try spawner.spawn(Spawn(command: backend.command, task: task, workspace: granted))
        } catch {
            throw .fault(.spawn("\(error)"))
        }

        return id
    }
}
