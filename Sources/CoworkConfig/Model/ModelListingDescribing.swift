/// `[cli.<id>.models]`: how a row lists its models.
public protocol ModelListingDescribing: Sendable {
  var source: ModelListSource { get }
  var args: [String] { get }
}
