import Foundation

/// The directory identity that holds a backend continuation's private state.
public struct IsolatedHomeLease: Sendable, Codable, Equatable, Hashable {
  public let path: String
  public let device: UInt64
  public let inode: UInt64

  public init(path: String, device: UInt64, inode: UInt64) {
    self.path = path
    self.device = device
    self.inode = inode
  }
}
