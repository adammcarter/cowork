import CoworkWorkers

public actor MemoryConversationInput: ConversationInput, Changing {
  public nonisolated let changes = Tally()
  public private(set) var frames: [ConversationFrame] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var closes = 0 {
    didSet { changes.add("changed") }
  }

  public var failure: InputFailure?

  public init() {}
  public func fail(_ failure: InputFailure) {
    self.failure = failure
  }

  public func send(_ frame: ConversationFrame) throws(InputFailure) {
    if let failure {
      throw failure
    }
    guard closes == 0 else { throw .closed }
    frames.append(frame)
  }

  public func closeInput() {
    closes += 1
  }
}
