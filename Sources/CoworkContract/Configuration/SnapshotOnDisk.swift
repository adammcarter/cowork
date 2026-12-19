/// Whether the file behind the snapshot in force still holds the bytes it was
/// read from.
///
/// The question is about CONTENT, not about the filesystem's bookkeeping: a file
/// rewritten with identical bytes has changed nothing a reader cares about, and
/// reporting it as changed would train people to ignore the field.
public enum SnapshotOnDisk: String, Codable, Sendable {
  case unchanged
  case changed
  /// The file could not be read to compare. Distinct from `unchanged` on
  /// purpose: a check that was not made is not a passing check.
  case unknown
}
