import Darwin
import Foundation

/// Stream directory names without materializing an inventory in memory.
struct RecordDirectoryNames {
  let url: URL
  func visit(_ body: (String) -> Void) throws {
    guard let directory = opendir(url.path) else {
      if errno == ENOENT {
        return
      }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    defer { closedir(directory) }
    while true {
      errno = 0
      guard let entry = readdir(directory) else {
        guard errno == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return
      }
      let name = withUnsafePointer(to: entry.pointee.d_name) { pointer in
        pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
          String(cString: $0)
        }
      }
      body(name)
    }
  }
}
