import CoworkFiles
import Darwin
import Foundation

/// Interleaves a filesystem change between open and the real descriptor inspection.
public struct MockInterceptingFileStatus: FileStatusReading {
  private let device: dev_t
  private let inode: ino_t
  private let change: @Sendable () throws -> Void

  public init(at path: String, change: @escaping @Sendable () throws -> Void) throws {
    var value = stat()
    guard lstat(path, &value) == 0 else { throw POSIXError(.ENOENT) }
    device = value.st_dev
    inode = value.st_ino
    self.change = change
  }

  public func status(of descriptor: Int32) throws -> stat {
    let value = try KernelFileStatus().status(of: descriptor)
    if value.st_dev == device, value.st_ino == inode {
      try change()
    }
    return try KernelFileStatus().status(of: descriptor)
  }
}
