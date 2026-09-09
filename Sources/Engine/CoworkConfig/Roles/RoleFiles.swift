import Darwin
import Foundation

public struct RoleFiles: RoleReading {
  public init() {}

  public func read(directory: String, project: Bool) -> RoleSnapshot {
    var status = stat()
    guard lstat(directory, &status) == 0 else {
      return RoleSnapshot(roles: [], warnings: errno == ENOENT ? [] : ["role.directory_unreadable"])
    }
    guard status.st_mode & S_IFMT == S_IFDIR,
          let entries = try? FileManager.default.contentsOfDirectory(atPath: directory)
    else {
      return RoleSnapshot(roles: [], warnings: ["role.directory_unreadable"])
    }
    var roles: [RoleTemplate] = []
    var warnings: [String] = []
    var names: Set<String> = []
    for entry in entries.sorted() where entry.hasSuffix(".role") {
      do {
        let role = try readFile(directory + "/" + entry, project: project)
        guard names.insert(role.toolName).inserted else { throw RoleFailure.malformed }
        roles.append(role)
      } catch { warnings.append("role.file_refused") }
    }
    return RoleSnapshot(roles: roles, warnings: warnings)
  }

  private func readFile(_ path: String, project: Bool) throws -> RoleTemplate {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { throw RoleFailure.unreadable }
    defer { close(descriptor) }
    var status = stat()
    guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
          status.st_size <= 81920 else { throw RoleFailure.unreadable }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    let bytes = try handle.read(upToCount: 81921) ?? Data()
    guard bytes.count <= 81920,
          let text = String(data: bytes, encoding: .utf8) else { throw RoleFailure.unreadable }
    return try RoleTemplate.parse(text, project: project)
  }
}
