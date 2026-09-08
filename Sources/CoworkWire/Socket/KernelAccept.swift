import Darwin

public struct KernelAccept: SocketAccepting {
  public init() {}

  public func accept(from descriptor: Int32) -> SocketAcceptance {
    let accepted = Darwin.accept(descriptor, nil, nil)
    return accepted >= 0 ? .accepted(accepted) : .failed(errno)
  }
}
