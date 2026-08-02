import Foundation

/// Where a dispatch stops being a decision and becomes a process. The
/// dispatcher decides; this performs.
public protocol Spawner: Sendable {
    func spawn(_ spawn: Spawn) throws
}

/// The real one: a child process, the task on its stdin.
public struct ProcessSpawner: Spawner {
    public init() {}

    public func spawn(_ spawn: Spawn) throws {
        let worker = Process()
        worker.executableURL = URL(fileURLWithPath: spawn.command[0])
        worker.arguments = Array(spawn.command.dropFirst())
        let stdin = Pipe()
        worker.standardInput = stdin
        try worker.run()
        stdin.fileHandleForWriting.write(Data(spawn.task.utf8))
        try stdin.fileHandleForWriting.close()
    }
}
