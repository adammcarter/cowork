import CoworkRecords
import CoworkWorkers
import Foundation

/// `ProcessSpawning` whose processes run Swift programs: each spawn is
/// recorded and runs the next program, then `fallback` for every spawn after.
///
/// Where `MockSpawner` replays a script, this answers what it is sent, so a
/// worker that negotiates a protocol, reads its stdin or writes a journal can
/// be played without a shell. Nothing is started and nothing sleeps.
public actor MockProgramSpawner: ProcessSpawning, Changing {
  public nonisolated let changes = Tally()
  public private(set) var specs: [ProcessSpec] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var handles: [MockProgramHandle] = [] {
    didSet { changes.add("changed") }
  }

  private var programs: [MockProgramHandle.Program]
  private let fallback: MockProgramHandle.Program
  private let containment: Containment
  private let pipeCapacity: Int

  /// - Parameters:
  ///   - programs: what the first spawns run, in order.
  ///   - containment: what the survivor survey finds; `clean` by default.
  ///   - pipeCapacity: how much stdin a pipe would take unread; a macOS pipe
  ///     buffer, 64 KiB, by default.
  ///   - fallback: what every spawn after `programs` runs.
  public init(
    programs: [MockProgramHandle.Program] = [],
    containment: Containment = .clean,
    pipeCapacity: Int = 65536,
    fallback: @escaping MockProgramHandle.Program = { _ in .exited(0) },
  ) {
    self.programs = programs
    self.fallback = fallback
    self.containment = containment
    self.pipeCapacity = pipeCapacity
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    specs.append(spec)
    let program = programs.isEmpty ? fallback : programs.removeFirst()
    let handle = MockProgramHandle(
      pid: Int32(2000 + handles.count),
      spec: spec,
      containment: containment,
      pipeCapacity: pipeCapacity,
    )
    await handle.run(program)
    handles.append(handle)
    return handle
  }

  /// Queues `program` for the next spawn not already given one.
  public func next(_ program: @escaping MockProgramHandle.Program) {
    programs.append(program)
  }

  /// Returns once `count` processes have been spawned, or on cancellation.
  public nonisolated func spawned(_ count: Int = 1) async -> Bool {
    await until { $0.handles.count >= count }
  }
}
