import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// `ProcessSpawning` with no process: every spawn is recorded and answers a
/// scripted run. The launcher's tests use this and never start a program.
public actor MockSpawner: ProcessSpawning, Changing {
  /// What a scripted process does: says these things, then ends this way.
  public struct Script: Sendable {
    public var stdout: Data
    public var stderr: Data
    public var ending: ProcessEvent
    /// How long it lingers before ending, so stop and timeout can be exercised.
    public var lingers: Duration
    /// Refuse the spawn itself, as a program that is not there would.
    public var refusal: SpawnFailure?
    /// What the survivor survey finds in this scripted world. `clean` by
    /// default — a scripted process leaves nothing behind unless the script
    /// says it does.
    public var containment: Containment

    public init(
      stdout: Data = Data(),
      stderr: Data = Data(),
      ending: ProcessEvent = .exited(0),
      lingers: Duration = .zero,
      refusal: SpawnFailure? = nil,
      containment: Containment = .clean,
    ) {
      self.stdout = stdout
      self.stderr = stderr
      self.ending = ending
      self.lingers = lingers
      self.refusal = refusal
      self.containment = containment
    }
  }

  public nonisolated let changes = Tally()
  public private(set) var specs: [ProcessSpec] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var handles: [MockHandle] = [] {
    didSet { changes.add("changed") }
  }

  private var scripts: [Script]
  private let fallback: Script
  private let clock: any Clock<Duration>

  /// Spawns answer the scripts in order, then `fallback` for every spawn after.
  ///
  /// The clock is the one a script's `lingers` runs on, so a test holding a
  /// ManualClock decides when a scripted process ends rather than waiting for
  /// it. Left out, it is a dial nobody turns: a script that lingers lingers
  /// until it is stopped, and one that does not ends at once.
  public init(
    scripts: [Script] = [],
    fallback: Script = Script(),
    clock: any Clock<Duration> = ManualClock(),
  ) {
    self.scripts = scripts
    self.fallback = fallback
    self.clock = clock
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    specs.append(spec)
    let script = scripts.isEmpty ? fallback : scripts.removeFirst()
    if let refusal = script.refusal {
      throw refusal
    }
    let handle = MockHandle(pid: Int32(1000 + handles.count), script: script, clock: clock)
    handles.append(handle)
    return handle
  }

  /// Returns once `count` processes have been spawned, or on cancellation.
  public nonisolated func spawned(_ count: Int = 1) async {
    await until { $0.handles.count >= count }
  }
}
