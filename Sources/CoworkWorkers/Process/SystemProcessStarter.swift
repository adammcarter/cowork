import CoworkRecords
import Foundation

/// Starts a spec the spawner has already judged: a detached process when it
/// carries kernel streams, a running one with pipes otherwise. This is the one
/// place a real child process is made.
struct SystemProcessStarter: ProcessSpawning {
  let surveying: any ContainmentSurveying
  let identifying: any ProcessIdentifying
  let signalling: any ProcessSignalling
  let clock: any Clock<Duration>

  func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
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
