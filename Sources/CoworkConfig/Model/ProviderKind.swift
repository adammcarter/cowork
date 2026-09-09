/// Which wire shape an HTTP endpoint speaks.
public enum ProviderKind: String, Equatable, Sendable {
  case openAICompatible = "openai_compatible"
  case anthropic
}
