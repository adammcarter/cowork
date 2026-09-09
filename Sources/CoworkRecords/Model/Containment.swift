/// What a survivor survey could claim about one dispatch after it ended.
///
/// A settlement fact of its own, orthogonal to the worker's outcome: a dispatch
/// may be `succeeded` with `survivors(1)`, and neither reading softens the
/// other. The vocabulary is closed and deliberately narrow — `clean` says the
/// declared mechanisms ran and found no verified survivor, never that the
/// machine is idle of this dispatch's work.
public enum Containment: Equatable, Sendable, Codable, CustomStringConvertible {
  /// Nobody has finished with this dispatch, so the question is still open.
  /// Different from `unchecked`, which says it was closed without being asked:
  /// a caller waits on one and not the other. Never persisted.
  case pending
  /// Nobody looked, and nobody is going to.
  case unchecked
  /// The declared mechanisms ran and found no verified survivor.
  case clean
  /// This many verified survivors outlived the survey's own kill. The one
  /// value here that asks a caller to do something about it.
  case survivors(Int)
  /// A required survey action could not be performed, so nothing can be
  /// claimed. A search that could not look must never report finding nothing.
  case fault

  public var description: String {
    switch self {
    case .pending: "pending"
    case .unchecked: "unchecked"
    case .clean: "clean"
    case let .survivors(count): "survivors(\(count))"
    case .fault: "fault"
    }
  }

  /// One string, because the stored form and the reported form are the same
  /// decision: a reader of the record file and a reader of `dispatch_status`
  /// must not have to learn two spellings of the same fact.
  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    guard let parsed = Containment(value) else {
      throw DecodingError.dataCorrupted(.init(
        codingPath: decoder.codingPath,
        debugDescription: "unknown containment verdict: \(value)",
      ))
    }
    self = parsed
  }

  public init?(_ value: String) {
    switch value {
    case "pending": self = .pending
    case "unchecked": self = .unchecked
    case "clean": self = .clean
    case "fault": self = .fault
    default:
      guard value.hasPrefix("survivors("), value.hasSuffix(")"),
            let count = Int(value.dropFirst("survivors(".count).dropLast()), count > 0
      else { return nil }
      self = .survivors(count)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }
}
