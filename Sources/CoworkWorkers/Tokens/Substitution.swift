/// The one filler. One pass over the text: each `{word}` that is a known token
/// with a value becomes the value; anything else in braces stays as written.
/// `replacing` never rescans what it inserts, so a value that contains a token
/// is inserted verbatim.
public struct Substitution: TokenFilling {
  private var braced: Regex<Substring> {
    /\{[a-z_]+\}/
  }

  public init() {}

  public func fill(_ text: String, with values: TokenValues) -> String {
    text.replacing(braced) { match in
      Token(rawValue: String(match.output)).flatMap {
        values[$0]
      } ?? String(match.output)
    }
  }
}
