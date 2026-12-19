import CoworkToolKit

/// Stands in for `HangUp`, noting the reader's going the same way, where a
/// test can wait for it rather than poll it.
public actor MockHangUp: HangUpNoticing, Changing {
  public nonisolated let changes = Tally()
  public private(set) var readerHasGone = false {
    didSet { changes.add("changed") }
  }

  public init() {}

  public func hangUp() {
    readerHasGone = true
  }
}
