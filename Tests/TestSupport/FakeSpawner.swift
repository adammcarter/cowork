import CoworkRecords
import CoworkWorkers
import Foundation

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

    public init(
      stdout: Data = Data(), stderr: Data = Data(), ending: ProcessEvent = .exited(0),
      lingers: Duration = .zero, refusal: SpawnFailure? = nil,
    ) {
      self.stdout = stdout
      self.stderr = stderr
      self.ending = ending
      self.lingers = lingers
      self.refusal = refusal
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

/// One scripted process. Says its stdout, then its stderr, lingers, then ends;
/// stopped early, it ends by signal at once.
public final class FakeHandle: ProcessHandle, @unchecked Sendable {
  public let pid: Int32
  public let events: AsyncStream<ProcessEvent>
  public private(set) var stopped = false
  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let lock = NSLock()
  private var ended = false
  private var task: Task<Void, Never>?

  init(pid: Int32, script: FakeSpawner.Script) {
    self.pid = pid
    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    self.events = events
    self.continuation = continuation
    if !script.stdout.isEmpty {
      continuation.yield(.output(.stdout, script.stdout))
    }
    if !script.stderr.isEmpty {
      continuation.yield(.output(.stderr, script.stderr))
    }
    task = nil
    task = Task { [weak self] in
      if script.lingers > .zero {
        try? await Task.sleep(for: script.lingers)
      }
      self?.end(with: script.ending)
    }
  }

  public func stop(gracePeriod _: Duration) async {
    markStopped()
    task?.cancel()
    end(with: .signalled(SIGTERM))
  }

  private func markStopped() {
    lock.withLock { stopped = true }
  }

  private func end(with ending: ProcessEvent) {
    let first: Bool = lock.withLock {
      guard !ended else { return false }
      ended = true
      return true
    }
    guard first else { return }
    continuation.yield(ending)
    continuation.finish()
  }
}
