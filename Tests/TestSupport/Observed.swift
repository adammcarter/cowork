/// A value written by a task that the test must observe without joining it.
public actor Observed<Value: Sendable> {
  public private(set) var value: Value?

  public init() {}

  public func put(_ value: Value) {
    self.value = value
  }
}
