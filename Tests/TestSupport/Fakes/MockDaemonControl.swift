import CoworkCLI

public actor MockDaemonControl: DaemonControlling {
  public private(set) var signalled: [Int32] = []
  /// How many times a signalled daemon is still seen alive before it goes.
  private var lingering: Int
  let pid: Int32?
  public init(pid: Int32? = nil, lingering: Int = 0) {
    self.pid = pid
    self.lingering = lingering
  }

  public func process(at configuration: String) -> Int32? {
    pid
  }

  public func signal(_ process: Int32) {
    signalled.append(process)
  }

  public func alive(_ process: Int32) -> Bool {
    guard signalled.contains(process) else { return true }
    guard lingering > 0 else { return false }
    lingering -= 1
    return true
  }
}
