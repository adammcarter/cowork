import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// `LaunchFileWriting` in memory: remembers what each launch wrote, and whether
/// it has been removed, so a test can ask "was the file there when spawn ran".
public final class MemoryLaunchFiles: LaunchFileWriting, Sendable {
  private struct State {
    var files: [DispatchID: [String: String]] = [:]
    var carriers: [DispatchID: String] = [:]
    var removed: Set<DispatchID> = []
    var refusing: Set<String> = []
    var refusesCleanup = false
    var carrierCleanup: StandingCleanup?
  }

  private let state = Mutex(State())
  private let root: String

  public init(root: String = "/scratch") {
    self.root = root
  }

  /// Paths this writer refuses, for the unwritable case.
  public var refusing: Set<String> {
    get { state.withLock { $0.refusing } }
    set { state.withLock { $0.refusing = newValue } }
  }

  /// The word cleanup reports for the carrier, when a test wants one other
  /// than the removal this writer would otherwise perform.
  public var carrierCleanup: StandingCleanup? {
    get { state.withLock { $0.carrierCleanup } }
    set { state.withLock { $0.carrierCleanup = newValue } }
  }

  public func write(
    _ contents: String, to path: String, for id: DispatchID, role: LaunchFileRole,
  ) throws {
    if refusing.contains(path) {
      throw NSError(
        domain: "MemoryLaunchFiles",
        code: 13,
        userInfo: [NSLocalizedDescriptionKey: "refused \(path)"],
      )
    }
    state.withLock {
      $0.files[id, default: [:]][path] = contents
      if role == .standing {
        $0.carriers[id] = path
      }
    }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    "\(root)/cowork-\(id.value)-servers.json"
  }

  public func standingDirectory(for id: DispatchID) -> String {
    "\(root)/standing/\(id.value)"
  }

  public var refusesCleanup: Bool {
    get { state.withLock { $0.refusesCleanup } }
    set { state.withLock { $0.refusesCleanup = newValue } }
  }

  public func removeAll(for id: DispatchID) throws -> LaunchCleanup {
    if refusesCleanup {
      throw POSIXError(.EACCES)
    }
    return state.withLock {
      _ = $0.removed.insert(id)
      guard $0.carriers[id] != nil else { return LaunchCleanup() }
      return LaunchCleanup(standing: $0.carrierCleanup ?? .removed)
    }
  }

  /// What a launch wrote, by path.
  public func written(for id: DispatchID) -> [String: String] {
    state.withLock { $0.files[id] ?? [:] }
  }

  /// The carrier's path, when this launch wrote one.
  public func carrier(for id: DispatchID) -> String? {
    state.withLock { $0.carriers[id] }
  }

  public func wasRemoved(_ id: DispatchID) -> Bool {
    state.withLock { $0.removed.contains(id) }
  }
}
