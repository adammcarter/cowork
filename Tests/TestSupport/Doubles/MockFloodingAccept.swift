import CoworkTransport
import Darwin

/// A finite acceptance flood that creates each descriptor only when accepted.
/// The listener, not fixture preallocation, owns the retained descriptor count.
public actor MockFloodingAccept: SocketAccepting {
  private let peer: Int32
  private let total: Int
  public private(set) var count = 0

  public init(duplicating peer: Int32, count: Int) {
    self.peer = peer
    total = count
  }

  public func accept(from descriptor: Int32) -> SocketAcceptance {
    guard count < total else { return .failed(EAGAIN) }
    let accepted = dup(peer)
    guard accepted >= 0 else { return .failed(errno) }
    count += 1
    return .accepted(accepted)
  }
}
