/// Which wire shape an HTTP endpoint speaks.
public enum ProviderKind: String, Equatable, Sendable, CaseIterable {
  case openAICompatible = "openai_compatible"
  case anthropic
}
