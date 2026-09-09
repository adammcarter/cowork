/// What became of a dispatch's standing carrier, observed rather than assumed.
///
/// Three words, and each one means exactly one thing, so a caller can branch on
/// it without reading English: cowork unlinked the file it created; the file
/// cowork created was already gone, which is neither a removal it performed nor
/// an attempt that failed; or the removal was attempted and did not happen.
public enum StandingCleanup: String, Codable, Sendable, Equatable, CaseIterable {
  case removed
  case alreadyAbsent = "already_absent"
  case failed
}
