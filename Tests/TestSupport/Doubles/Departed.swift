import CoworkDaemon
import CoworkTransport

/// Whether the daemon has gone, and how.
///
/// A task cannot be asked whether it has finished without waiting for it, and
/// waiting is exactly the thing several of these rules are about — a daemon
/// that must NOT leave yet is only provable if you can ask without blocking.
public actor Departed: Changing {
  public nonisolated let changes = Tally()
  public private(set) var departure: Departure? {
    didSet { changes.add("changed") }
  }

  public init() {}

  public var hasGone: Bool {
    departure != nil
  }

  public func note(_ departure: Departure) {
    self.departure = departure
  }
}
