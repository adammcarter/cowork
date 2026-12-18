import CoworkDaemon
import CoworkTransport

/// The machine a verb runs against: whose home an unnamed path resolves in,
/// which process is asking, and how a daemon is reached and controlled.
///
/// The executable's `main` builds the one real host; every verb is handed it.
/// A test hands a fake with temporary roots, so no test can reach the user's
/// own `~/.cowork` or start a real session.
public protocol BinaryHosting: Sendable {
  /// The home an unnamed configuration or records root resolves in.
  var home: String { get }
  /// The process this invocation is, as its hello states it.
  var process: any ProcessDescribing { get }
  /// What each binary's build is called.
  var builds: any BuildNaming { get }
  /// The clock a verb waits on between attempts to reach the daemon.
  var clock: any Clock<Duration> { get }
  /// A fresh way in to the daemon, for one connection attempt.
  func connection() -> any BinaryConnecting
  /// A fresh way to find and stop the daemon.
  func control() -> any DaemonControlling
}
