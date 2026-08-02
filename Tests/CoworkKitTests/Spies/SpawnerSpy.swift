import CoworkKit
import Foundation

/// Records what the dispatcher asked for instead of performing it. A dispatch
/// test's subject is the decision, so the spawn is where the test stops.
final class SpawnerSpy: Spawner, @unchecked Sendable {
    enum Fault: Error, Equatable { case cannotStart }

    private let lock = NSLock()
    private var recorded: [Spawn] = []
    private let refuses: Bool

    init(refuses: Bool = false) {
        self.refuses = refuses
    }

    var spawns: [Spawn] {
        lock.withLock { recorded }
    }

    func spawn(_ spawn: Spawn) throws {
        if refuses { throw Fault.cannotStart }
        lock.withLock { recorded.append(spawn) }
    }
}
