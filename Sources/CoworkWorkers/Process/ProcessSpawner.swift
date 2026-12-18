import CoworkRecords
import Foundation

/// The one real spawner, over Foundation's Process.
///
/// Stdin is written on a task of its own, so a program that never reads it
/// cannot block the spawn. Each stream has a suspending reader and a bounded output
/// queue. The ending follows EOF or the 250 ms post-exit drain allowance.
public struct ProcessSpawner: ProcessSpawning {
  let surveying: any ContainmentSurveying
  let identifying: any ProcessIdentifying
  let signalling: any ProcessSignalling
  let clock: any Clock<Duration>

  /// The signalling and the clock are what a stop's grace and a drain's
  /// allowance run on; both default to the real ones.
  public init(
    surveying: any ContainmentSurveying = ContainmentSurvey(
      discovery: SystemProcessDiscovery(),
    ),
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    signalling: any ProcessSignalling = SystemProcessSignals(),
    clock: any Clock<Duration> = ContinuousClock(),
  ) {
    self.surveying = surveying
    self.identifying = identifying
    self.signalling = signalling
    self.clock = clock
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    // Before the working directory is so much as looked at: a bare or relative
    // image resolves against a directory the caller supplied, and a repository
    // carrying a file named after the configured agent would become the worker.
    guard spec.executable.hasPrefix("/") else { throw .imageNotAbsolute(spec.executable) }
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
        return try DetachedProcess(
          spec,
          streams: streams,
          signalling: signalling,
          clock: clock,
        )
      }
      return try await RunningProcess(
        spec,
        surveying: surveying,
        identifying: identifying,
        signalling: signalling,
        clock: clock,
      )
    } catch {
      throw .failed("\(error)")
    }
  }
}
