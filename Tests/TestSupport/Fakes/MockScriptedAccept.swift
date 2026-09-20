import CoworkDaemon
import CoworkTransport
import Darwin

public actor MockScriptedAccept: SocketAccepting {
  private var results: [SocketAcceptance]
  public private(set) var count = 0

  public init(_ results: [SocketAcceptance]) {
    self.results = results
  }

  public func accept(from descriptor: Int32) -> SocketAcceptance {
    count += 1
    return results.isEmpty ? .failed(EAGAIN) : results.removeFirst()
  }
}
