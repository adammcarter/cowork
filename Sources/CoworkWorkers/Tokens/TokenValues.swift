/// The values known at one dispatch, by token. A token with no value here is
/// left as written, so a reader of the built invocation can see it was never
/// supplied rather than see an empty string.
public struct TokenValues: Equatable, Sendable {
  private var values: [Token: String]

  public init(_ values: [Token: String] = [:]) {
    // `{task}` is never a substitution value, whatever a caller passes.
    self.values = values.filter { $0.key != .task }
  }

  public subscript(token: Token) -> String? {
    get { values[token] }
    set { values[token] = token == .task ? nil : newValue }
  }

  public var known: Set<Token> {
    Set(values.keys)
  }
}
