import CoworkRecords
import Foundation

/// The one real spawner, over Foundation's Process.
///
/// Stdin is written on a task of its own, so a program that never reads it
/// cannot block the spawn. Each stream has a suspending reader and a bounded output
/// queue. The ending follows EOF or the 250 ms post-exit drain allowance.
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
      if let streams = spec.kernelStreams {
        return try DetachedProcess(spec, streams: streams)
      }
      return try await RunningProcess(spec)
    } catch {
      throw .failed("\(error)")
    }
  }
}
