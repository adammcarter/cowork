import Darwin

/// A directory known by where it is and which one it was: a replacement at the
/// same path, a symlink or another user's directory is not the same directory.
public struct DirectoryIdentity: Sendable, Hashable {
  public let path: String
  public let device: UInt64
  public let inode: UInt64

  public init(
    path: String,
    device: UInt64,
    inode: UInt64,
  ) {
    self.path = path
    self.device = device
    self.inode = inode
  }

  /// True while the path is still this user's directory, the same one by
  /// device and inode: existence alone is not retained state.
  public var isPresent: Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
      && status.st_uid == geteuid() && UInt64(status.st_dev) == device
      && UInt64(status.st_ino) == inode
  }
}
