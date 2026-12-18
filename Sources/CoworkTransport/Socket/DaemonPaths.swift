import Foundation

/// Where a daemon's own files sit: beside the configuration file it serves.
///
/// That is what a cowork IS — one daemon per configuration file — and it is
/// what keeps a test's daemon off the owner's lock without anybody remembering
/// to arrange it: a session pointing its configuration somewhere else gets a
/// daemon of its own for free.
public struct DaemonPaths: Equatable, Sendable {
  /// The configuration file this daemon serves.
  public let configuration: String

  public init(configuration: String) {
    self.configuration = configuration
  }

  /// The daemon's own directory, owner-only, beside the configuration.
  public var directory: String {
    URL(filePath: configuration)
      .deletingLastPathComponent()
      .appending(path: "run", directoryHint: .isDirectory)
      .path(percentEncoded: false)
  }

  /// The daemon's own stderr: the one file it writes each fault's detail to.
  public var log: String {
    inRun("cowork-next.log")
  }

  /// The file held for the daemon's serving tenure, so that "one" is true.
  public var lock: String {
    inRun("\(name).lock")
  }

  /// Which process is serving, written where anything can read it.
  public var servingProcess: String {
    inRun("\(name).pid")
  }

  /// The way in, owner-only, taken only by whoever holds the lock. Named after
  /// the configuration file for the same reason the lock is: a fixed name would
  /// give two configuration files sitting side by side one socket between them.
  public var socket: String {
    inRun("\(name).sock")
  }

  /// **NAMED AFTER THE CONFIGURATION FILE, not just its directory.** A fixed
  /// name under `run/` would give two configuration files sitting side by side
  /// one lock between them — which is the opposite of the rule this whole thing
  /// exists for, and it fails silently: the second daemon simply never starts.
  private var name: String {
    let component = URL(filePath: configuration).lastPathComponent
    return component.isEmpty ? "cowork" : component
  }

  private func inRun(_ file: String) -> String {
    URL(filePath: directory).appending(path: file).path(percentEncoded: false)
  }
}
