import CoworkConfig
import CoworkFiles
import CoworkRecords
import Darwin
import Foundation

actor FileIsolatedHomes: IsolatedHomeProviding {
  let root: URL?
  private var owned: [DispatchID: URL] = [:]

  init(root: URL?) {
    self.root = root
  }

  func prepare(_ selection: any IsolationDescribing, for id: DispatchID) throws -> String {
    let seed = try selection.seed.isEmpty ? nil : IsolationSeed(selection.seed)
    guard let root else { throw LaunchRefusal.invalidChoice("isolation.records_unavailable") }
    let directory = root.appending(path: "dispatches/\(id.value)/home-\(UUID().uuidString)")
    try FilePermissions.createDirectory(at: directory)
    owned[id] = directory
    do {
      if let seed {
        try copy(seed, into: directory)
      }
      return directory.path
    } catch {
      try remove(for: id)
      throw error
    }
  }

  func remove(for id: DispatchID) throws {
    var directories = try recovered(for: id)
    if let directory = owned[id], !directories.contains(directory) {
      directories.append(directory)
    }
    for directory in directories {
      try remove(directory)
    }
    owned[id] = nil
  }

  /// The dispatch records directory is an engine-owned namespace. Its UUID home
  /// names survive owner loss without putting a host path into the public record.
  private func recovered(for id: DispatchID) throws -> [URL] {
    guard let root else { return [] }
    let directory = root.appending(path: "dispatches/\(id.value)")
    let children: [URL]
    do { children = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil,
    ) } catch CocoaError.fileReadNoSuchFile { return [] }
    return children.filter {
      $0.lastPathComponent.hasPrefix("home-")
        && UUID(uuidString: String($0.lastPathComponent.dropFirst(5))) != nil
    }
  }

  private func remove(_ directory: URL) throws {
    var status = stat()
    if lstat(directory.path, &status) != 0 {
      if errno == ENOENT {
        return
      }
      throw LaunchRefusal.invalidChoice("isolation.cleanup_unreadable")
    }
    guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == geteuid() else {
      throw LaunchRefusal.invalidChoice("isolation.cleanup_untrusted")
    }
    try FileManager.default.removeItem(at: directory)
  }

  private func copy(_ seed: IsolationSeed, into directory: URL) throws {
    let path = directory.appending(path: seed.name).path
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw LaunchRefusal.invalidChoice("isolation.seed_copy_failed") }
    defer { close(descriptor) }
    guard fchmod(descriptor, 0o600) == 0 else {
      throw LaunchRefusal.invalidChoice("isolation.seed_copy_failed")
    }
    try FilePermissions.stripACL(descriptor)
    try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: seed.bytes)
  }
}
