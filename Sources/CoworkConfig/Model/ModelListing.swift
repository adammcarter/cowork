/// `[cli.<id>.models]`, as loaded.
public struct ModelListing: ModelListingDescribing {
  public let source: ModelListSource
  public let args: [String]
  public init(source: ModelListSource, args: [String]) {
    self.source = source
    self.args = args
  }
}
