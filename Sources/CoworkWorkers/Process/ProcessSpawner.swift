import CoworkRecords
import Foundation

/// The one real spawner, over Foundation's Process.
///
/// Stdin is written on a task of its own, so a program that never reads it
/// cannot block the spawn. Each stream has a suspending reader and a bounded output
/// queue. The ending follows EOF or the 250 ms post-exit drain allowance.
public struct ProcessSpawner: ProcessSpawning {
  /// What starts a spec once it has passed every check here.
  let starting: any ProcessSpawning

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
    starting = SystemProcessStarter(
      surveying: surveying,
      identifying: identifying,
      signalling: signalling,
      clock: clock,
    )
  }

  /// Judges specs as the real spawner does, and hands the ones that pass to
  /// `starting` instead of the operating system.
  init(starting: any ProcessSpawning) {
    self.starting = starting
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    // Before the working directory is so much as looked at: a bare or relative
    // image resolves against a directory the caller supplied, and a repository
    // carrying a file named after the configured agent would become the worker.
    guard spec.executable.hasPrefix("/") else { throw .imageNotAbsolute(spec.executable) }
    guard !holdsNUL(spec) else { throw .nulByte }
    guard FileManager.default.isExecutableFile(atPath: spec.executable) else {
      throw .noSuchExecutable(spec.executable)
    }
    if let directory = spec.workingDirectory {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory),
            isDirectory.boolValue
      else { throw .noSuchDirectory(directory) }
    }
    return try await starting.spawn(spec)
  }

  private func holdsNUL(_ spec: ProcessSpec) -> Bool {
    let parts = [spec.executable, spec.workingDirectory ?? ""] + spec.arguments
      + spec.environment.flatMap { [$0.key, $0.value] }
    return parts.contains { $0.utf8.contains(0) }
  }
}
