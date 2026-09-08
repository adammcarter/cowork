import Darwin
import Foundation

/// Holding both descriptors prevents inode reuse and ancestor redirection during
/// cleanup. A replaced final component is never ours to remove.
struct WrittenLaunchFile: Sendable {
  private let directory: FileHandle
  private let file: FileHandle
  private let name: String

  init(_ contents: String, at url: URL) throws {
    let parent = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let parentFD = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard parentFD >= 0 else { throw Self.failure() }
    directory = FileHandle(fileDescriptor: parentFD, closeOnDealloc: true)
    name = url.lastPathComponent
    let temporary = ".cowork-\(UUID().uuidString)"
    let descriptor = openat(parentFD, temporary, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw Self.failure() }
    file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { Self.remove(temporary, from: parentFD, matching: descriptor) }
    try file.write(contentsOf: Data(contents.utf8))
    // Atomically publish only into an absent name, including dangling symlinks.
    guard renameatx_np(parentFD, temporary, parentFD, name, UInt32(RENAME_EXCL)) == 0 else {
      throw Self.failure()
    }
  }

  func remove() {
    Self.remove(name, from: directory.fileDescriptor, matching: file.fileDescriptor)
    try? file.close()
    try? directory.close()
  }

  private static func remove(_ name: String, from directory: Int32, matching file: Int32) {
    var written = stat()
    var current = stat()
    guard fstat(file, &written) == 0,
          fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
          current.st_mode & S_IFMT == S_IFREG,
          current.st_uid == geteuid(),
          current.st_dev == written.st_dev, current.st_ino == written.st_ino else { return }
    _ = unlinkat(directory, name, 0)
  }

  private static func failure() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
