/// One failure type in the catalogue: its name and a sample of every case.
public struct CataloguedFailure: Sendable {
  public let typeName: String
  private let make: @Sendable (String) -> [FailureSample]

  public init(
    typeName: String,
    make: @escaping @Sendable (String) -> [FailureSample],
  ) {
    self.typeName = typeName
    self.make = make
  }

  /// One sample of every case, each carrying `detail` where it holds text.
  public func samples(detail: String) -> [FailureSample] {
    make(detail)
  }
}
