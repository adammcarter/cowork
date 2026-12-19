import Darwin
import Foundation

/// Both lock families pin and validate their directory and regular lock inode.
public struct SecureLockFile {
  private let path: String
  private let inspecting: any FileStatusReading

  public init(path: String, inspecting: any FileStatusReading = KernelFileStatus()) {
    self.path = path
    self.inspecting = inspecting
  }

  // @use-case:files.locking.a-lock-file-is-pinned-to-a-trusted-inode#code
  public func open() throws -> Int32 {
    let url = URL(filePath: path)
    let parent = url.deletingLastPathComponent()
    try FilePermissions.createDirectories(at: parent)
    let directory = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard directory >= 0 else { throw failure(parent.path) }
    defer { close(directory) }
    try trust(directory, at: parent.path, directory: true)
    try FilePermissions.stripACL(directory)
    let descriptor = openat(
      directory,
      url.lastPathComponent,
      O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC,
      0o600,
    )
    guard descriptor >= 0 else { throw failure(path) }
    do {
      try trust(descriptor, at: path, directory: false)
      guard fchmod(descriptor, 0o600) == 0 else { throw failure(path) }
      try FilePermissions.stripACL(descriptor)
      return descriptor
    } catch {
      close(descriptor)
      throw error
    }
  }

  // @use-case:end files.locking.a-lock-file-is-pinned-to-a-trusted-inode#code

  private func trust(_ descriptor: Int32, at path: String, directory: Bool) throws {
    let status = try inspecting.status(of: descriptor)
    guard status.st_uid == geteuid() else {
      throw FileAccessFailure(path: path, reason: "not owned by the running user")
    }
    guard status.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
      throw FileAccessFailure(path: path, reason: "not a regular lock file or directory")
    }
    if directory, status.st_mode & 0o7777 != 0o700 {
      throw FileAccessFailure(path: path, reason: "lock parent must be 0700")
    }
  }

  private func failure(_ path: String) -> FileAccessFailure {
    FileAccessFailure(path: path, reason: "lock open or permissions failed with errno \(errno)")
  }
}
