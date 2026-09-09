import CoworkFiles
import Darwin
import Foundation

/// Set permissions on the new inode, then publish through its held directory.
/// A leaf replacement never redirects a permission change to somebody else's file.
struct AtomicRecordFile {
  let url: URL
  private let publishing: any FilePublishing

  init(url: URL, publishing: any FilePublishing = KernelFilePublication()) {
    self.url = url
    self.publishing = publishing
  }

  func write(_ data: Data, exclusively: Bool = false, durable: Bool = false) throws {
    try write(exclusively: exclusively, durable: durable) { try $0.write(contentsOf: data) }
  }

  func write(
    exclusively: Bool = false,
    durable: Bool = false,
    producing: (FileHandle) throws -> Void,
  ) throws {
    let parent = open(
      url.deletingLastPathComponent().path,
      O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC,
    )
    guard parent >= 0 else { throw Self.failure() }
    defer { close(parent) }
    let temporary = ".cowork-\(UUID().uuidString)"
    let descriptor = openat(
      parent,
      temporary,
      O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
      0o600,
    )
    guard descriptor >= 0 else { throw Self.failure() }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer {
      try? handle.close()
      unlinkat(parent, temporary, 0)
    }
    guard fchmod(descriptor, 0o600) == 0 else { throw Self.failure() }
    try FilePermissions.stripACL(descriptor)
    try producing(handle)
    if durable, fsync(descriptor) != 0 {
      throw Self.failure()
    }
    try publishing.publish(
      temporary,
      in: parent,
      as: url.lastPathComponent,
      exclusively: exclusively,
    )
    if durable, fsync(parent) != 0 {
      throw Self.failure()
    }
  }

  private static func failure() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
