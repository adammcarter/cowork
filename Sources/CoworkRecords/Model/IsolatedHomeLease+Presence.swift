import CoworkContract
import CoworkFiles

public extension IsolatedHomeLease {
  /// Discovery checks identity as well as existence: a replacement is not retained state.
  var isPresent: Bool {
    DirectoryIdentity(path: path, device: device, inode: inode).isPresent
  }
}
