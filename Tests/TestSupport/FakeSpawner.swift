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

    public init(
      stdout: Data = Data(),
      stderr: Data = Data(),
      ending: ProcessEvent = .exited(0),
      lingers: Duration = .zero,
      refusal: SpawnFailure? = nil,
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
public final class FakeHandle: ProcessHandle, Sendable {
  private struct State {
    var stopped = false
    var ended = false
    var lingering: Task<Void, Never>?
  }

  public let pid: Int32
  public let events: AsyncStream<ProcessEvent>
  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let state = Mutex(State())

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
    let lingering = Task { [weak self] in
      if script.lingers > .zero {
        try? await Task.sleep(for: script.lingers)
      }
      self?.end(with: script.ending)
    }
    state.withLock { $0.lingering = lingering }
  }

  public var stopped: Bool {
    state.withLock { $0.stopped }
  }

  public func stop(gracePeriod _: Duration) async {
    let lingering = state.withLock { state -> Task<Void, Never>? in
      state.stopped = true
      return state.lingering
    }
    lingering?.cancel()
    end(with: .signalled(SIGTERM))
  }

  private func end(with ending: ProcessEvent) {
    let first: Bool = state.withLock { state in
      guard !state.ended else { return false }
      state.ended = true
      return true
    }
    guard first else { return }
    continuation.yield(ending)
    continuation.finish()
  }
}
