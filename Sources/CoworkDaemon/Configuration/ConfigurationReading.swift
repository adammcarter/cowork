import CoworkConfig
import CoworkTransport

/// Today's configuration file, read afresh.
///
/// The daemon asks this once per attaching session, which is the whole reason a
/// daemon is worth having: a fix installed at lunchtime used to reach nothing
/// that was already running, because a session's server was frozen at whatever
/// the configuration was when that session started.
public protocol ConfigurationReading: Sendable {
  /// Reads and loads the file. Throws when today's file will not load, in words
  /// a person can act on — a file that walks and opens but will not load is
  /// exactly the edit somebody is halfway through typing.
  func read() async throws(ConfigurationFault) -> any ConfigurationDescribing
}
