import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// `ProcessSpawning` with no process: every spawn is recorded and answers a
/// scripted run. The launcher's tests use this and never start a program.
public actor FakeSpawner: ProcessSpawning {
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

  public private(set) var specs: [ProcessSpec] = []
  public private(set) var handles: [FakeHandle] = []
  private var scripts: [Script]
  private let fallback: Script

  /// Spawns answer the scripts in order, then `fallback` for every spawn after.
  public init(scripts: [Script] = [], fallback: Script = Script()) {
    self.scripts = scripts
    self.fallback = fallback
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    specs.append(spec)
    let script = scripts.isEmpty ? fallback : scripts.removeFirst()
    if let refusal = script.refusal {
      throw refusal
    }
    let handle = FakeHandle(pid: Int32(1000 + handles.count), script: script)
    handles.append(handle)
    return handle
  }
}
