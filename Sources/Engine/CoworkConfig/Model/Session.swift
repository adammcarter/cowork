/// `[cli.<id>.session]`, as loaded.
public struct Session: SessionDescribing {
  public let protocolName: SessionProtocol
  public let args: [String]
  public let resumeArgs: [String]?
  public let driver: String?
  public let turnSeconds: Int?
  public let inputWaitSeconds: Int?
  public let totalSeconds: Int?

  public init(
    protocolName: SessionProtocol,
    args: [String],
    resumeArgs: [String]? = nil,
    driver: String? = nil,
    turnSeconds: Int? = nil,
    inputWaitSeconds: Int? = nil,
    totalSeconds: Int? = nil,
  ) {
    self.protocolName = protocolName
    self.args = args
    self.resumeArgs = resumeArgs
    self.driver = driver
    self.turnSeconds = turnSeconds
    self.inputWaitSeconds = inputWaitSeconds
    self.totalSeconds = totalSeconds
  }
}
