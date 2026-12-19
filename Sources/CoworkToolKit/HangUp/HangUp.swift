/// The one hang-up a worker session shares between its transport and its tools.
public actor HangUp: HangUpNoticing {
  public private(set) var readerHasGone = false

  public init() {}

  public func hangUp() {
    readerHasGone = true
  }
}
