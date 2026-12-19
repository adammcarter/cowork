import Darwin
import Foundation

/// Cowork's own copy of a detached worker's task file. The child's stdin is
/// the same open file, so the two share one read offset, and what lies past it
/// when the child ends is exactly what the child never read.
actor FileBacklog: InputBacklogMeasuring {
  private var descriptor: Int32?
  private var last: Int?

  /// Duplicates `task` close-on-exec: the copy shares the file's offset, and
  /// no child inherits it.
  init(_ task: FileHandle) throws {
    let copy = fcntl(task.fileDescriptor, F_DUPFD_CLOEXEC, 0)
    guard copy >= 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    descriptor = copy
  }

  deinit {
    if let descriptor {
      Darwin.close(descriptor)
    }
  }

  func unreadBytes() -> Int? {
    guard let descriptor else { return last }
    var status = stat()
    let offset = lseek(descriptor, 0, SEEK_CUR)
    guard offset >= 0, fstat(descriptor, &status) == 0 else {
      last = nil
      return nil
    }
    last = max(0, Int(status.st_size) - Int(offset))
    return last
  }

  func release() -> Int? {
    let final = unreadBytes()
    if let descriptor {
      Darwin.close(descriptor)
    }
    descriptor = nil
    return final
  }
}
