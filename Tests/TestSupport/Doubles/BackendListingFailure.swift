/// What came back instead of a listing, spelled out so a failing test names it.
public struct BackendListingFailure: Error, CustomStringConvertible {
  public let result: String
  public var description: String {
    "expected a backend listing, got " + result
  }
}
