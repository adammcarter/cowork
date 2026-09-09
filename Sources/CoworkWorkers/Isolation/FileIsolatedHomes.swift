import CoworkConfig
import CoworkFiles
import CoworkRecords
import Darwin
import Foundation

actor FileIsolatedHomes: IsolatedHomeProviding {
  let root: URL?
  let inspecting: any FileStatusReading
  private var owned: [DispatchID: IsolatedHomeLease] = [:]

  init(root: URL?, inspecting: any FileStatusReading = KernelFileStatus()) {
    self.inspecting = inspecting
    self.root = root
  }

  func prepare(_ selection: any IsolationDescribing, for id: DispatchID) throws -> String {
    let seed = try selection.seed.isEmpty ? nil : IsolationSeed(selection.seed)
    guard let root else { throw LaunchRefusal.invalidChoice("isolation.records_unavailable") }
    try LegacyRecordRoot(root: root).requireNative(for: id)
    let directory = root.appending(path: "dispatches/\(id.value)/home-\(UUID().uuidString)")
    try FilePermissions.createDirectory(at: directory)
    var status = stat()
    guard lstat(directory.path, &status) == 0 else {
      throw LaunchRefusal.invalidChoice("isolation.identity_unreadable")
    }
    owned[id] = IsolatedHomeLease(
      path: directory.path,
      device: UInt64(status.st_dev),
      inode: UInt64(status.st_ino),
    )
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

  func lease(for id: DispatchID) -> IsolatedHomeLease? {
    owned[id]
  }

  func inherit(_ home: IsolatedHomeLease, for id: DispatchID) throws -> String {
    try validate(home)
    owned[id] = home
    return home.path
  }

  func reclaim(_ home: IsolatedHomeLease) throws {
    try validate(home)
    try FileManager.default.removeItem(atPath: home.path)
  }

  func remove(for id: DispatchID) throws {
    if let home = owned[id] {
      if FileManager.default.fileExists(atPath: home.path) {
        try reclaim(home)
      }
      owned[id] = nil
      return
    }
    for directory in try recovered(for: id) {
      try remove(directory)
    }
  }

  private func validate(_ home: IsolatedHomeLease) throws {
    guard let root else { throw LaunchRefusal.invalidChoice("isolation.records_unavailable") }
    try LegacyRecordRoot(root: root).requireNative()
    let directory = URL(filePath: home.path)
    let owner = directory.deletingLastPathComponent()
    guard let id = DispatchID(owner.lastPathComponent), !id.isLegacy,
          owner.deletingLastPathComponent().path == root.appending(path: "dispatches").path,
          directory.lastPathComponent.hasPrefix("home-"),
          UUID(uuidString: String(directory.lastPathComponent.dropFirst(5))) != nil,
          home.isPresent
    else { throw LaunchRefusal.invalidChoice("isolation.home_untrusted") }
    for path in [
      root,
      owner.deletingLastPathComponent(),
      owner,
      directory,
    ] {
      try validateDirectory(path, mask: path == root ? 0o022 : 0o077)
    }
  }

  private func validateDirectory(_ path: URL, mask: mode_t) throws {
    let descriptor = open(path.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw LaunchRefusal.invalidChoice("isolation.home_untrusted") }
    defer { close(descriptor) }
    let status = try inspecting.status(of: descriptor)
    guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == geteuid(),
          status.st_mode & mask == 0, try !FilePermissions.hasACL(descriptor)
    else {
      throw LaunchRefusal.invalidChoice("isolation.home_untrusted")
    }
  }

  /// Recover pre-lease or interrupted provisioning only inside the native namespace.
  private func recovered(for id: DispatchID) throws -> [URL] {
    guard let root else { return [] }
    try LegacyRecordRoot(root: root).requireNative(for: id)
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
