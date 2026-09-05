/// Something from the schema together with where it sits, as a dotted path:
/// `cli.session.turn_seconds`, `general.workers.attachment`.
///
/// Tables and keys do not know their own place — the same table could sit
/// under two parents — so the place is attached when the schema is walked.
public struct Placed<Value: Sendable>: Sendable {
  public let path: String
  public let value: Value

  public init(path: String, _ value: Value) {
    self.path = path
    self.value = value
  }
}
