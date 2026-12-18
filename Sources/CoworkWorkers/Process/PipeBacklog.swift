import Darwin
import Foundation

/// Cowork's own read side of a child's stdin pipe, held only to count what is
/// still in it. It never reads. A pipe keeps its bytes for as long as any read
/// side is open, so the count outlives the child's exit and says exactly what
/// the child left behind.
actor PipeBacklog: InputBacklogMeasuring {
  /// `FIONREAD` from <sys/filio.h>, `_IOR('f', 127, int)`, which Swift does
  /// not import.
  private static let bytesReadable = UInt(0x4004_667F)
  private var descriptor: Int32?
  private var last: Int?

  /// Duplicates `reading` close-on-exec, so no child inherits it. Made before
  /// the spawn, while the parent still holds the read side.
  init(_ reading: FileHandle) throws {
    let copy = fcntl(reading.fileDescriptor, F_DUPFD_CLOEXEC, 0)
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
    var count: Int32 = 0
    let answer = withUnsafeMutablePointer(to: &count) {
      ioctl(descriptor, Self.bytesReadable, $0)
    }
    last = answer == 0 ? Int(count) : nil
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
