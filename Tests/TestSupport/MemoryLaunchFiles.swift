import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// `LaunchFileWriting` in memory: remembers what each launch wrote, and whether
/// it has been removed, so a test can ask "was the file there when spawn ran".
public final class MemoryLaunchFiles: LaunchFileWriting, Sendable {
  private struct State {
    var files: [DispatchID: [String: String]] = [:]
    var removed: Set<DispatchID> = []
    var refusing: Set<String> = []
    var refusesCleanup = false
  }

  private let state = Mutex(State())

  public init() {}

  /// Paths this writer refuses, for the unwritable case.
  public var refusing: Set<String> {
    get { state.withLock { $0.refusing } }
    set { state.withLock { $0.refusing = newValue } }
  }

  public func write(_ contents: String, to path: String, for id: DispatchID) throws {
    if refusing.contains(path) {
      throw NSError(
        domain: "MemoryLaunchFiles",
        code: 13,
        userInfo: [NSLocalizedDescriptionKey: "refused \(path)"],
      )
    }
    state.withLock { $0.files[id, default: [:]][path] = contents }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    "/scratch/cowork-\(id.value)-servers.json"
  }

  public var refusesCleanup: Bool {
    get { state.withLock { $0.refusesCleanup } }
    set { state.withLock { $0.refusesCleanup = newValue } }
  }

  public func removeAll(for id: DispatchID) throws -> [String] {
    if refusesCleanup {
      throw POSIXError(.EACCES)
    }
    state.withLock { _ = $0.removed.insert(id) }
    return []
  }

  /// What a launch wrote, by path.
  public func written(for id: DispatchID) -> [String: String] {
    state.withLock { $0.files[id] ?? [:] }
  }

  public func wasRemoved(_ id: DispatchID) -> Bool {
    state.withLock { $0.removed.contains(id) }
  }
}
