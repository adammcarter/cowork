import Darwin

/// One socket, as the kernel knows it: device and inode, which survive nothing
/// — a closed descriptor's number is handed out again within the same process
/// and often within the same millisecond, but the socket behind it is gone.
package struct SocketIdentity: Equatable, Sendable {
  private let device: dev_t
  private let inode: ino_t
  private let known: Bool

  package init(of descriptor: Int32) {
    var status = stat()
    known = fstat(descriptor, &status) == 0
    device = status.st_dev
    inode = status.st_ino
  }

  /// Whether this number still names the socket it named when we were made.
  package func still(describes descriptor: Int32) -> Bool {
    guard known else { return false }
    var status = stat()
    guard fstat(descriptor, &status) == 0 else { return false }
    return status.st_dev == device && status.st_ino == inode
  }
}
