import CoworkRecords
import Foundation
import Synchronization

/// The one real spawner, over Foundation's Process.
///
/// Stdin is written on a task of its own, so a program that never reads it
/// cannot block the spawn. Each stream is read on its own handler into the
/// event stream, and the ending is sent once both streams have drained, so a
/// reader never sees an exit before the last bytes that preceded it.
public struct ProcessSpawner: ProcessSpawning {
  public init() {}

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    guard FileManager.default.isExecutableFile(atPath: spec.executable) else {
      throw .noSuchExecutable(spec.executable)
    }
    if let directory = spec.workingDirectory {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory),
            isDirectory.boolValue
      else { throw .noSuchDirectory(directory) }
    }
    do {
      return try RunningProcess(spec)
    } catch {
      throw .failed("\(error)")
    }
  }
}
