import CoworkFiles
import Darwin
import Foundation

public struct RoleFiles: RoleReading {
  private let inspecting: any FileStatusReading
  public init(inspecting: any FileStatusReading = KernelFileStatus()) {
    self.inspecting = inspecting
  }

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
    var paths: [String: [String]] = [:]
    for entry in entries.sorted() where entry.hasSuffix(".role") {
      do {
        let role = try readFile(directory + "/" + entry, project: project)
        paths[role.toolName, default: []].append(entry)
        roles.append(role)
      } catch {
        // The entry already names the file; a failure that carries its whole
        // path would put the user's directories into a diagnostic.
        // @use-case:tools.rendering.no-failure-detail-reaches-the-client#role-refusal-worded
        let reason = (error as? RoleFailure)?.rawValue
          ?? (error as? FileAccessFailure)?.reason
          ?? RoleFailure.unreadable.rawValue
        // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#role-refusal-worded
        warnings.append("role.file_refused: \(entry): \(reason)")
      }
    }
    let duplicates = Set(paths.keys.filter { (paths[$0]?.count ?? 0) > 1 })
    for name in duplicates.sorted() {
      for file in paths[name] ?? [] {
        warnings.append("role.duplicate: \(file): \(name)")
      }
    }
    return RoleSnapshot(
      roles: roles.filter { !duplicates.contains($0.toolName) },
      warnings: warnings,
    )
  }

  private func readFile(_ path: String, project: Bool) throws -> RoleTemplate {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { throw RoleFailure.unreadable }
    defer { close(descriptor) }
    let status = try inspecting.status(of: descriptor)
    guard status.st_mode & S_IFMT == S_IFREG,
          status.st_size <= 81920 else { throw RoleFailure.unreadable }
    if !project {
      guard status.st_uid == geteuid() else { throw RoleFailure.notOwned }
      guard status.st_mode & 0o022 == 0 else {
        throw FileAccessFailure(
          path: path,
          reason: "role.writable-by-another: "
            + String(format: "%04o", status.st_mode & 0o7777),
        )
      }
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    let bytes = try handle.read(upToCount: 81921) ?? Data()
    guard bytes.count <= 81920,
          let text = String(data: bytes, encoding: .utf8) else { throw RoleFailure.unreadable }
    // Over the bytes that were READ, so the digest describes the template that
    // was parsed rather than whatever is at the path a moment later.
    return try RoleTemplate.parse(text, project: project)
      .read(from: path, digest: ContentDigest.of(bytes))
  }
}
