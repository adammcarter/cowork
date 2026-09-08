import CoworkRecords
import Foundation
import Synchronization

/// Writes to disk and remembers what it wrote per launch.
public final class LaunchFileWriter: LaunchFileWriting, Sendable {
  private let written = Mutex<[DispatchID: [WrittenLaunchFile]]>([:])
  private let scratch: String

  public init(scratch: String = NSTemporaryDirectory()) {
    self.scratch = scratch
  }

  public func write(_ contents: String, to path: String, for id: DispatchID) throws {
    let file = try WrittenLaunchFile(contents, at: URL(fileURLWithPath: path))
    written.withLock { $0[id, default: []].append(file) }
  }

  public func toolServerConfigPath(for id: DispatchID) -> String {
    URL(filePath: scratch).appending(path: "cowork-\(id.value)-servers.json").path
  }

  public func removeAll(for id: DispatchID) {
    let files = written.withLock { $0.removeValue(forKey: id) ?? [] }
    for file in files {
      file.remove()
    }
  }
}
