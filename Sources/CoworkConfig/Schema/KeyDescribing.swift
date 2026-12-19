/// One key: its name, what it holds, whether it must be there, and why.
public protocol KeyDescribing: Sendable {
  var name: String { get }
  var type: ValueType { get }
  var requirement: Requirement { get }
  /// The schema version this key first appeared in.
  var since: Int { get }
  /// One sentence a reader of the document sees.
  var meaning: String { get }
}

public extension KeyDescribing {
  /// The value used when the key is absent, if absence means "the default"
  /// rather than "not this feature".
  var defaultValue: String? {
    if case let .optional(default: value) = requirement {
      return value
    }
    return nil
  }
}
