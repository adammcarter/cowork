/// Told how much of a response body has arrived, each time more of it does.
///
/// Production observes nothing. A test that cuts a connection mid-body waits on
/// this for the bytes to have reached the reader before it cuts, rather than
/// guessing how long their delivery takes.
public protocol CatalogueBodyObserving: Sendable {
  /// The body has reached `total` bytes so far.
  func received(_ total: Int)
}
