import CoworkContract
import Darwin

public extension IsolatedHomeLease {
  /// Discovery checks identity as well as existence: a replacement is not retained state.
  var isPresent: Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
      && status.st_uid == geteuid() && UInt64(status.st_dev) == device
      && UInt64(status.st_ino) == inode
  }
}
