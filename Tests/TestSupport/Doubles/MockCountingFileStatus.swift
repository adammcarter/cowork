import CoworkFiles
import Darwin
import Foundation
import Synchronization

/// Counts record inode inspections while retaining real filesystem validation.
public actor MockCountingFileStatus: FileStatusReading {
  private nonisolated let count = Mutex(0)
  public init() {}
  public nonisolated var recordReads: Int {
    count.withLock { $0 }
  }

  public nonisolated func status(of descriptor: Int32) throws -> stat {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    if fcntl(descriptor, F_GETPATH, &buffer) == 0,
       String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
       .hasSuffix("/record.json")
    {
      count.withLock { $0 += 1 }
    }
    return try KernelFileStatus().status(of: descriptor)
  }
}
