import CoworkWorkers
import Foundation

/// `ProcessSpawning` for a worker that runs one process per turn: each spawn
/// is recorded and answers the next scripted turn, which says nothing until the
/// test releases it. No program is started and nothing waits on a clock.
public actor MockTurnSpawner: ProcessSpawning {
  public private(set) var specs: [ProcessSpec] = []
  private var handles: [MockTurnHandle] = []
  private var answers: [Data]
  private let spawned = Tally()

  /// Each spawn says the next of these when released, and nothing after them.
  public init(answers: [Data]) {
    self.answers = answers
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    specs.append(spec)
    let answer = answers.isEmpty ? Data() : answers.removeFirst()
    let handle = MockTurnHandle(pid: Int32(2000 + handles.count), answer: answer)
    handles.append(handle)
    spawned.add("spawn")
    return handle
  }

  /// Lets the turn'th process (from one) answer and exit, once it is spawned.
  public func release(turn: Int) async {
    await spawned.reach("spawn", turn)
    handles[turn - 1].release()
  }
}
