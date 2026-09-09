/// Whether a handle issued by this dispatch may ever be witnessed at all.
///
/// It has ONE cause. What proves an issuer is an acceptance row against the
/// real agent, checked every build like every other row; a registry of issuers
/// proven to echo a handle back would be a second answer nothing in the product
/// would ever add to. So `forfeited` means exactly one thing: this handle's
/// chain crossed an acknowledged backend change, and every descendant inherits
/// that for ever.
public enum ContinuationWitness: String, Sendable, Codable, Equatable {
  case proven
  case forfeited
}
