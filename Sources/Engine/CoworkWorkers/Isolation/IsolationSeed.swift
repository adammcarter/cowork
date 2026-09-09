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
    guard descriptor >= 0 else { throw LaunchRefusal.invalidChoice("isolation.seed_untrusted") }
    defer { close(descriptor) }
    let status = try inspecting.status(of: descriptor)
    guard status.st_uid == geteuid(),
          status.st_mode & S_IFMT == S_IFREG,
          [0o400, 0o600].contains(Int(status.st_mode & 0o777)),
          try !FilePermissions.hasACL(descriptor)
    else {
      throw LaunchRefusal.invalidChoice("isolation.seed_untrusted")
    }
    let bound = 1024 * 1024
    guard status.st_size <= bound
    else { throw LaunchRefusal.invalidChoice("isolation.seed_oversized") }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    bytes = try handle.read(upToCount: bound + 1) ?? Data()
    guard bytes.count <= bound
    else { throw LaunchRefusal.invalidChoice("isolation.seed_oversized") }
    name = URL(filePath: path).lastPathComponent
  }
}
