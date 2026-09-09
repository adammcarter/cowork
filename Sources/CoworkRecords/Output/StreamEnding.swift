/// How one channel stopped, in its own words. Cowork saw one of exactly four
/// things happen, and only one of them proves the worker had finished speaking.
public enum StreamEnding: String, Equatable, Sendable, Codable, CaseIterable {
  /// The writer closed and the channel reached end-of-file.
  case eof
  /// The read itself failed; what was left is unknown.
  case readFault = "read_fault"
  /// Cowork stopped listening while the channel was still open.
  case forcedCutoff = "forced_cutoff"
  /// The process that was reading went away without closing the channel.
  case lostOwner = "lost_owner"

  /// Only a clean end-of-file makes the retained bytes a complete suffix.
  public var isCompleteSuffix: Bool {
    self == .eof
  }
}
