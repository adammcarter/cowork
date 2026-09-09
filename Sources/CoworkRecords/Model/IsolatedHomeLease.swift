import Darwin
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

  /// Discovery checks identity as well as existence: a replacement is not retained state.
  public var isPresent: Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
      && status.st_uid == geteuid() && UInt64(status.st_dev) == device
      && UInt64(status.st_ino) == inode
  }
}
