import CoworkWorkers

/// A driver fake records exact frames and can refuse transfer without a real process.
public actor FakeSessionDriver: SessionDriving {
  public nonisolated let processPerTurn: Bool
  public private(set) var frames: [ConversationFrame] = []
  public private(set) var continuations: [String?] = []
  public private(set) var closes = 0
  private let failure: InputFailure?

  public init(processPerTurn: Bool = false, failure: InputFailure? = nil) {
    self.processPerTurn = processPerTurn
    self.failure = failure
  }

  public func advance(
    _ frame: ConversationFrame, continuation: String?, current _: any ProcessHandle,
  ) throws(InputFailure) -> (any ProcessHandle)? {
    if let failure {
      throw failure
    }
    frames.append(frame)
    continuations.append(continuation)
    return nil
  }

  public func close(_: any ProcessHandle) {
    closes += 1
  }
}
