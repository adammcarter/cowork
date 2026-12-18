/// A value written by a task that the test must observe without joining it.
public actor Observed<Value: Sendable>: Changing {
  public nonisolated let changes = Tally()
  public private(set) var value: Value? {
    didSet { changes.add("changed") }
  }

  public init() {}

  public func put(_ value: Value) {
    self.value = value
  }
}
