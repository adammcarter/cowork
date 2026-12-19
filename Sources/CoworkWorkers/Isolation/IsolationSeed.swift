import CoworkFiles
import Darwin
import Foundation

/// Read through the validated descriptor so replacing a pathname cannot replace its bytes.
struct IsolationSeed {
  let name: String
  let bytes: Data

  init(_ path: String, inspecting: any FileStatusReading = KernelFileStatus()) throws {
    let path = InvocationBuilder.expandingHome(path)
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { throw LaunchRefusal.choice(.isolation(.seedUntrusted)) }
    defer { close(descriptor) }
    let status = try inspecting.status(of: descriptor)
    guard status.st_uid == geteuid(),
          status.st_mode & S_IFMT == S_IFREG,
          [0o400, 0o600].contains(Int(status.st_mode & 0o777)),
          try !FilePermissions.hasACL(descriptor)
    else {
      throw LaunchRefusal.choice(.isolation(.seedUntrusted))
    }
    let bound = 1024 * 1024
    guard status.st_size <= bound
    else { throw LaunchRefusal.choice(.isolation(.seedOversized)) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    bytes = try handle.read(upToCount: bound + 1) ?? Data()
    guard bytes.count <= bound
    else { throw LaunchRefusal.choice(.isolation(.seedOversized)) }
    name = URL(filePath: path).lastPathComponent
  }

  /// A private copy in `directory`, never through a link and never over a file.
  func write(into directory: URL) throws {
    let path = directory.appending(path: name).path
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw LaunchRefusal.choice(.home(.seedCopyFailed)) }
    defer { close(descriptor) }
    guard fchmod(descriptor, 0o600) == 0 else {
      throw LaunchRefusal.choice(.home(.seedCopyFailed))
    }
    try FilePermissions.stripACL(descriptor)
    try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: bytes)
  }
}
