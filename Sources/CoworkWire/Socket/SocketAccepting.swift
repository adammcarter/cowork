/// One nonblocking accept attempt, preserving errno across suspension.
public protocol SocketAccepting: Sendable {
  func accept(from descriptor: Int32) async -> SocketAcceptance
}
