import CoworkWorkers

public actor MemoryConversationInput: ConversationInput {
  public private(set) var frames: [ConversationFrame] = []
  public private(set) var closes = 0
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
