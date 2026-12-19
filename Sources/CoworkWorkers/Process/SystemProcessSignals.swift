import Darwin

/// The kernel's own `kill` and `getpgid`.
public struct SystemProcessSignals: ProcessSignalling {
  public init() {}

  @discardableResult
  public func send(
    _ signal: Int32,
    to pid: Int32,
  ) -> Bool {
    kill(pid, signal) == 0
  }

  public func group(of pid: Int32) -> Int32? {
    let group = getpgid(pid)
    return group < 0 ? nil : group
  }
}
