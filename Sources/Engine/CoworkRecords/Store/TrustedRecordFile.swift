import CoworkFiles
import Darwin
import Foundation

/// Pin each namespace component before decoding an inventory entry.
struct TrustedRecordFile {
  let url: URL
  let inspecting: any FileStatusReading
  let privateParent: Bool

  init(url: URL, inspecting: any FileStatusReading, privateParent: Bool = true) {
    self.url = url
    self.inspecting = inspecting
    self.privateParent = privateParent
  }

  func read(maximumBytes: Int? = nil) throws -> Data? {
    let directory = url.deletingLastPathComponent()
    let dispatches = directory.deletingLastPathComponent()
    guard let parent = try opened(dispatches.path, flags: O_DIRECTORY) else { return nil }
    defer { close(parent) }
    try trust(parent, at: dispatches.path, type: S_IFDIR, privateMode: privateParent)
    guard let dispatch = try opened(
      directory.lastPathComponent,
      flags: O_DIRECTORY,
      in: parent,
      named: directory.path,
    ) else { return nil }
    defer { close(dispatch) }
    try trust(dispatch, at: directory.path, type: S_IFDIR)
    guard let file = try opened(
      url.lastPathComponent,
      flags: O_NONBLOCK,
      in: dispatch,
      named: url.path,
    ) else { return nil }
    defer { close(file) }
    try trust(file, at: url.path, type: S_IFREG)
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
    if let maximumBytes {
      let bytes = try handle.read(upToCount: maximumBytes + 1) ?? Data()
      guard bytes.count <= maximumBytes else {
        throw FileAccessFailure(path: url.path, reason: "legacy read exceeds byte limit")
      }
      return bytes
    }
    return try handle.readToEnd() ?? Data()
  }

  private func opened(
    _ path: String,
    flags: Int32,
    in parent: Int32 = AT_FDCWD,
    named: String? = nil,
  ) throws -> Int32? {
    let descriptor = openat(parent, path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | flags)
    guard descriptor >= 0 else {
      if errno == ENOENT {
        return nil
      }
      throw FileAccessFailure(
        path: named ?? path,
        reason: "cannot open without following links: errno \(errno)",
      )
    }
    return descriptor
  }

  private func trust(
    _ descriptor: Int32,
    at path: String,
    type: mode_t,
    privateMode: Bool = false,
  ) throws {
    let status = try inspecting.status(of: descriptor)
    guard status.st_uid == geteuid() else {
      throw FileAccessFailure(path: path, reason: "not owned by the running user")
    }
    guard status.st_mode & S_IFMT == type else {
      throw FileAccessFailure(path: path, reason: "not the required regular file or directory")
    }
    if privateMode, status.st_mode & 0o7777 != 0o700 {
      throw FileAccessFailure(path: path, reason: "dispatches parent must be 0700")
    }
  }
}
