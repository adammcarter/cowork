import CoworkRecords
import Foundation
import Synchronization

/// Writes to disk and remembers what it wrote per launch.
public final class LaunchFileWriter: LaunchFileWriting, Sendable {
  private let written = Mutex<[DispatchID: [String]]>([:])
  private let scratch: String

  public init(scratch: String = NSTemporaryDirectory()) {
    self.scratch = scratch
  }

  public func write(_ contents: String, to path: String, for id: DispatchID) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true,
    )
    try Data(contents.utf8).write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    written.withLock { $0[id, default: []].append(path) }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    URL(filePath: scratch).appending(path: "cowork-\(id.value)-servers.json").path
  }

  public func removeAll(for id: DispatchID) {
    let paths = written.withLock { $0.removeValue(forKey: id) ?? [] }
    for path in paths {
      try? FileManager.default.removeItem(atPath: path)
    }
  }
}
