import CoworkBackends

/// `CatalogueBodyObserving` that counts what has arrived, so a test can wait
/// for a number of body bytes to have reached the reader.
public struct MockBodyArrivals: CatalogueBodyObserving {
  private let counts = Tally()

  public init() {}

  public func received(_ total: Int) {
    counts.set("bytes", to: total)
  }

  /// Returns once `bytes` have arrived, or once this task is cancelled.
  public func reach(_ bytes: Int) async {
    await counts.reach("bytes", bytes)
  }
}
