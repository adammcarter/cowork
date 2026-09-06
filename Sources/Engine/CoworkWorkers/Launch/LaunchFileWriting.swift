import Foundation

/// The files a launch writes before the process starts, and removes at
/// settlement. Owner-only, and never anywhere but where the launch says.
public protocol LaunchFileWriting: Sendable {
  func write(_ contents: String, to path: String, for id: DispatchID) throws
  /// Where a flag row\'s servers file goes: beside the record, never in a workspace.
  func toolServerConfigPath(for id: DispatchID) -> String
  /// Removes every file written for this launch.
  func removeAll(for id: DispatchID)
}

import CoworkRecords

/// Writes to disk and remembers what it wrote per launch.
public final class LaunchFileWriter: LaunchFileWriting, @unchecked Sendable {
  private let lock = NSLock()
  private var written: [DispatchID: [String]] = [:]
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
    lock.withLock { written[id, default: []].append(path) }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    (scratch as NSString).appendingPathComponent("cowork-\(id.value)-servers.json")
  }

  public func removeAll(for id: DispatchID) {
    let paths = lock.withLock { written.removeValue(forKey: id) ?? [] }
    for path in paths {
      try? FileManager.default.removeItem(atPath: path)
    }
  }
}
