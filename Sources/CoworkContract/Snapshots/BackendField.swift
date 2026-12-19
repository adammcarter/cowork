/// One named component of what a backend row IS, as the fingerprint measures it.
public struct BackendField: Sendable, Codable, Equatable {
  /// The configured key this measures, spelt as the configuration spells it —
  /// `resume_args`, `continuation_field`, `env.API_KEY` — so a refusal names
  /// something the reader can go and look at.
  public let name: String
  /// What was measured. For a `committed` field this is a commitment and never
  /// the value.
  public let value: String
  /// Whether `value` is a commitment rather than the thing itself, so a diff
  /// knows it may name the field and must not print either end.
  public let committed: Bool

  public init(name: String, value: String, committed: Bool = false) {
    self.name = name
    self.value = value
    self.committed = committed
  }
}
