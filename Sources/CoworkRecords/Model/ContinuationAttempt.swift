/// The lineage pointer and everything cowork sent on its strength.
///
/// Written the moment a follow-up is ADMITTED, long before anything is
/// witnessed — which is why nothing may derive a continuation VERDICT from its
/// presence alone. The handle it names is the one cowork sent; what came back
/// is the record's own `continuation`, and the comparison of the two is the
/// only thing that can earn `continued`.
public struct ContinuationAttempt: Sendable, Codable, Equatable {
  public let predecessor: DispatchID
  /// The handle cowork put on this launch's argv. Kept for the comparison, and
  /// never published: it is a capability against a conversation the caller
  /// never asked for.
  public let handleSent: String
  /// The transition a caller acknowledged to buy this launch, if it needed one.
  /// Recorded whole, so a later reader sees WHICH change was approved rather
  /// than merely that something was.
  public let acknowledged: BackendTransition?

  public init(
    predecessor: DispatchID,
    handleSent: String,
    acknowledged: BackendTransition? = nil,
  ) {
    self.predecessor = predecessor
    self.handleSent = handleSent
    self.acknowledged = acknowledged
  }
}
