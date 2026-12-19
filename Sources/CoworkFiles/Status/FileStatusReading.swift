import Darwin

/// Descriptor metadata, with a syscall seam for presenting foreign account owners.
public protocol FileStatusReading: Sendable {
  func status(of descriptor: Int32) throws -> stat
}
