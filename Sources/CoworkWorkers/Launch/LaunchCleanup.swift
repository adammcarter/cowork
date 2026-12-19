import CoworkContract
import CoworkRecords

/// What settlement observed while reconciling a launch's own files: notes for
/// anything it could not prove it owned, and the carrier's fate in one word.
public struct LaunchCleanup: Equatable, Sendable {
  public let notes: [String]
  /// Nil when this dispatch never had a standing carrier.
  public let standing: StandingCleanup?

  public init(notes: [String] = [], standing: StandingCleanup? = nil) {
    self.notes = notes
    self.standing = standing
  }
}
