import Darwin

/// The kernel account behind an accepted local connection, before hello decoding.
public protocol PeerIdentifying: Sendable {
  func uid(of descriptor: Int32) throws -> uid_t
}
