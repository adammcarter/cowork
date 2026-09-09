import CoworkCLI

public actor FakeDaemonControl: DaemonControlling {
  public private(set) var signalled: [Int32] = []
  let pid: Int32?
  public init(pid: Int32? = nil) {
    self.pid = pid
  }

  public func process(at configuration: String) -> Int32? {
    pid
  }

  public func signal(_ process: Int32) {
    signalled.append(process)
  }

  public func alive(_ process: Int32) -> Bool {
    !signalled.contains(process)
  }
}
