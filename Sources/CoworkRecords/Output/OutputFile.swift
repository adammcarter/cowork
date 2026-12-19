import CoworkFiles
import Darwin
import Foundation

/// All stream access opens the final component without following links. A FIFO
/// cannot park an open, and fstat checks the actual descriptor before any I/O.
struct OutputFile {
  let url: URL
  private let inspecting: any FileStatusReading

  init(url: URL, inspecting: any FileStatusReading = KernelFileStatus()) {
    self.url = url
    self.inspecting = inspecting
  }

  // @use-case:records.output.output-goes-beside-a-record-and-nowhere-else#code
  func open(writing: Bool = false) throws -> FileHandle {
    let mode = writing ? O_WRONLY | O_CREAT | O_APPEND : O_RDONLY
    let descriptor = Darwin.open(url.path, mode | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      let status = try inspecting.status(of: descriptor)
      guard status.st_mode & S_IFMT == S_IFREG else {
        throw FileAccessFailure(path: url.path, reason: "not a regular file")
      }
      guard status.st_uid == geteuid() else {
        throw FileAccessFailure(path: url.path, reason: "not owned by the running user")
      }
      // Atomic publication may unlink this inode after open. A reader still
      // holds a complete snapshot; a writer must not append to a retired inode.
      guard writing ? status.st_nlink == 1 : status.st_nlink <= 1 else {
        throw FileAccessFailure(
          path: url.path,
          reason: "unsafe link count \(status.st_nlink) for \(writing ? "write" : "read")",
        )
      }
      if writing {
        guard fchmod(descriptor, 0o600) == 0 else {
          throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try FilePermissions.stripACL(descriptor)
      }
      return handle
    } catch {
      try? handle.close()
      throw error
    }
  }

  // @use-case:end records.output.output-goes-beside-a-record-and-nowhere-else#code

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

  /// At most `maximumBytes` from `offset`; empty at or past the end.
  func read(from offset: Int, maximumBytes: Int) throws -> Data {
    let handle = try open()
    defer { try? handle.close() }
    let size = try handle.seekToEnd()
    guard UInt64(offset) < size else { return Data() }
    try handle.seek(toOffset: UInt64(offset))
    return try handle.read(upToCount: maximumBytes) ?? Data()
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
