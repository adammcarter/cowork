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

  /// A digest of the bytes the file holds RIGHT NOW, or nil when it cannot be
  /// read to compare. Never throws: a file that will not open is a state a
  /// server reports, not an error in whoever asked.
  ///
  /// Distinct from `read` because this must not care whether the file loads. An
  /// edit somebody is halfway through typing has changed the file, and the
  /// caller is entitled to know that whether or not the result parses.
  func digest() async -> String?

  /// What the filesystem says about the file without reading it, or nil when
  /// it cannot say. Two equal stamps are taken to mean the bytes have not
  /// moved; nil means every look digests.
  func stamp() async -> FileStamp?
}

public extension ConfigurationReading {
  /// Nothing to compare with, so nothing is claimed. A reader that cannot show
  /// its bytes leaves the answer at `unknown` rather than at a guess.
  func digest() async -> String? {
    nil
  }

  /// Nothing cheap to say, so every look digests.
  func stamp() async -> FileStamp? {
    nil
  }
}
