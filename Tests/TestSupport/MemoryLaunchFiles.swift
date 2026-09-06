import CoworkRecords
import CoworkWorkers
import Foundation

/// `LaunchFileWriting` in memory: remembers what each launch wrote, and whether
/// it has been removed, so a test can ask "was the file there when spawn ran".
public final class MemoryLaunchFiles: LaunchFileWriting, @unchecked Sendable {
  private let lock = NSLock()
  private var files: [DispatchID: [String: String]] = [:]
  private var removed: Set<DispatchID> = []
  /// Paths this writer refuses, for the unwritable case.
  public var refusing: Set<String> = []

  public init() {}

  public func write(_ contents: String, to path: String, for id: DispatchID) throws {
    if refusing.contains(path) {
      throw NSError(
        domain: "MemoryLaunchFiles",
        code: 13,
        userInfo: [NSLocalizedDescriptionKey: "refused \(path)"],
      )
    }
    lock.withLock { files[id, default: [:]][path] = contents }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    "/scratch/cowork-\(id.value)-servers.json"
  }

  public func removeAll(for id: DispatchID) {
    lock.withLock { _ = removed.insert(id) }
  }

  /// What a launch wrote, by path.
  public func written(for id: DispatchID) -> [String: String] {
    lock.withLock { files[id] ?? [:] }
  }

  public func wasRemoved(_ id: DispatchID) -> Bool {
    lock.withLock { removed.contains(id) }
  }
}
