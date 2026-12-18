/// EVERY BACKEND THE SNAPSHOT HOLDS, AND WHICH SNAPSHOT THAT IS.
///
/// The rows are per-backend evidence. The two fields beside them are about the
/// server: whether the file behind the snapshot it is quoting still holds those
/// bytes, and — when it does not load at all — the word for the reader's refusal.
///
/// Without them, somebody edits a configuration file, lists backends, sees the
/// old rows, and concludes their edit was wrong. It was not; the server is still
/// running the snapshot from before it.
public struct BackendsListing: Codable, Sendable {
  public let rows: [BackendDescription]
  /// `unchanged`, `changed`, or `unknown` — and `unknown` really is unknown. A
  /// check that was not made is not a passing check.
  public let snapshotOnDisk: String
  /// `configuration.unloadable` when today's file will not load. No competing
  /// reason is computed here; the reader's own sentence names the file and
  /// quotes it, so it goes to the daemon log and the attaching command line.
  public let configurationReason: String?

  public init(
    rows: [BackendDescription],
    snapshotOnDisk: String = SnapshotOnDisk.unknown.rawValue,
    configurationReason: String? = nil,
  ) {
    self.rows = rows
    self.snapshotOnDisk = snapshotOnDisk
    self.configurationReason = configurationReason
  }
}
