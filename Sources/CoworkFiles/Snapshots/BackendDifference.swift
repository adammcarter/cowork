//: @use-case:files.snapshots.a_difference_ranks_nothing#code
/// One field of a backend row that is not the same in two snapshots, with both
/// ends of it where both ends may be shown.
///
/// A refusal that said only "something changed" would send the caller looking
/// for it themselves, which is the opposite of a question they can put to their
/// user. Nothing here ranks or excuses a difference: which changes are
/// acceptable is the person's decision, not cowork's.
public struct BackendDifference: Sendable, Codable, Equatable, CustomStringConvertible {
  /// The two ends of a field whose value is a commitment. The name is not the
  /// secret and is still named; neither commitment is printed, because a
  /// commitment in a diagnostic is a disclosure channel for the thing it exists
  /// to keep out of one.
  public static let wasCommitted = "committed"
  public static let nowCommitted = "moved"

  public let field: String
  public let before: String
  public let after: String

  public var description: String {
    "\(field): \(before) → \(after)"
  }

  public init(field: String, before: String, after: String) {
    self.field = field
    self.before = before
    self.after = after
  }
}

//: @use-case:end files.snapshots.a_difference_ranks_nothing#code
