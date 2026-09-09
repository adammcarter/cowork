import CoworkFiles
import Darwin
import Foundation

/// All stream access opens the final component without following links. A FIFO
/// cannot park an open, and fstat checks the actual descriptor before any I/O.
struct OutputFile {
  let url: URL

  func open(writing: Bool = false) throws -> FileHandle {
    let mode = writing ? O_WRONLY | O_CREAT | O_APPEND : O_RDONLY
    let descriptor = Darwin.open(url.path, mode | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var status = stat()
    guard fstat(descriptor, &status) == 0,
          status.st_mode & S_IFMT == S_IFREG,
          status.st_uid == geteuid(), status.st_nlink == 1
    else {
      try? handle.close()
      throw POSIXError(.EPERM)
    }
    if writing {
      guard fchmod(descriptor, 0o600) == 0 else { throw POSIXError(.EPERM) }
      try FilePermissions.stripACL(descriptor)
    }
    return handle
  }

  func append(_ data: Data) throws {
    let handle = try open(writing: true)
    defer { try? handle.close() }
    try handle.write(contentsOf: data)
  }

  func read() throws -> Data {
    let handle = try open()
    defer { try? handle.close() }
    return try handle.readToEnd() ?? Data()
  }

  func trim(to ceiling: Int) throws -> Int {
    let handle = try open()
    defer { try? handle.close() }
    let size = try handle.seekToEnd()
    guard size > UInt64(ceiling) else { return 0 }
    try handle.seek(toOffset: size - UInt64(ceiling))
    let kept = try handle.readToEnd() ?? Data()
    try AtomicRecordFile(url: url).write(kept)
    return Int(size) - kept.count
  }

  func synchronize() throws {
    let handle = try open()
    defer { try? handle.close() }
    guard fsync(handle.fileDescriptor) == 0
    else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
  }

  func permissions(_ mode: mode_t) throws {
    let handle = try open()
    defer { try? handle.close() }
    try FilePermissions.stripACL(handle.fileDescriptor)
    guard fchmod(handle.fileDescriptor, mode) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }
}
