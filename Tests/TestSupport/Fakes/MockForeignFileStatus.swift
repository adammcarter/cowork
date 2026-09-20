import CoworkFiles
import Darwin
import Foundation

/// Real metadata except for the selected inode's uid; no privileged chown needed.
public struct MockForeignFileStatus: FileStatusReading {
  private let device: dev_t
  private let inode: ino_t

  public init(at path: String) throws {
    var value = stat()
    guard lstat(path, &value) == 0 else { throw POSIXError(.ENOENT) }
    device = value.st_dev
    inode = value.st_ino
  }

  public func status(of descriptor: Int32) throws -> stat {
    var value = try KernelFileStatus().status(of: descriptor)
    if value.st_dev == device, value.st_ino == inode {
      value.st_uid = geteuid() + 1
    }
    return value
  }
}
