import CoworkContract
import CoworkFiles
import CoworkRecords
import Darwin
import Foundation

/// A persisted ownership tag survives the writer. Directory identity prevents
/// cleanup from following a redirected parent; replacements never inherit custody.
struct WrittenLaunchFile: Sendable {
  let plan: LaunchFile
  private let directory: FileHandle
  private let file: FileHandle

  private static let attribute = "com.cowork.launch-owner"

  static func plan(at url: URL, role: LaunchFileRole = .ordinary) throws -> LaunchFile {
    let parent = url.deletingLastPathComponent()
    try FilePermissions.createDirectories(at: parent)
    let descriptor = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw failure() }
    defer { close(descriptor) }
    var directory = stat()
    guard fstat(descriptor, &directory) == 0 else { throw failure() }
    return LaunchFile(
      path: url.path,
      token: UUID().uuidString,
      directoryDevice: directory.st_dev,
      directoryInode: directory.st_ino,
      role: role,
    )
  }

  init(_ contents: String, as plan: LaunchFile) throws {
    self.plan = plan
    let url = URL(fileURLWithPath: plan.path)
    let parent = try Self.parent(of: plan)
    directory = FileHandle(fileDescriptor: parent, closeOnDealloc: true)
    let temporary = ".cowork-\(plan.token)"
    let descriptor = openat(parent, temporary, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw Self.failure() }
    file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { _ = unlinkat(parent, temporary, 0) }
    try FilePermissions.stripACL(descriptor)
    let tag = Data(plan.token.utf8)
    let tagged = tag.withUnsafeBytes {
      fsetxattr(descriptor, Self.attribute, $0.baseAddress, $0.count, 0, XATTR_CREATE)
    }
    guard tagged == 0 else { throw Self.failure() }
    try file.write(contentsOf: Data(contents.utf8))
    // Atomically publish only into an absent name, including dangling symlinks.
    guard renameatx_np(parent, temporary, parent, url.lastPathComponent, UInt32(RENAME_EXCL)) == 0
    else {
      throw Self.failure()
    }
  }

  /// The live writer retains the original directory through a rename. Recovery
  /// uses the same conditional unlink after proving the persisted parent instead.
  func remove() throws -> Removal {
    let name = URL(fileURLWithPath: plan.path).lastPathComponent
    return try Self.remove(
      name, from: directory.fileDescriptor, ownedBy: plan.token, matching: file.fileDescriptor,
    ).naming(plan.path)
  }

  static func remove(_ plan: LaunchFile) throws -> Removal {
    let directory: Int32
    do { directory = try parent(of: plan) } catch let error as POSIXError {
      if error.code == .ENOENT {
        return .absent
      }
      if [.ESTALE, .ELOOP, .ENOTDIR].contains(error.code) {
        return .retained("launch-file parent changed; retained unproven file at \(plan.path)")
      }
      throw error
    }
    defer { close(directory) }
    // The final name decides the carrier's word; the temporary is residue from
    // a writer that died mid-publish and only ever contributes notes.
    let final = try remove(
      URL(fileURLWithPath: plan.path).lastPathComponent, from: directory, ownedBy: plan.token,
    ).naming(plan.path)
    let temporary = try remove(".cowork-\(plan.token)", from: directory, ownedBy: plan.token)
      .naming(plan.path)
    return Removal(
      notes: final.notes + temporary.notes,
      alreadyAbsent: final.alreadyAbsent,
    )
  }

  private static func parent(of plan: LaunchFile) throws -> Int32 {
    let path = URL(fileURLWithPath: plan.path).deletingLastPathComponent().path
    let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw failure() }
    var current = stat()
    guard fstat(descriptor, &current) == 0 else {
      let error = failure()
      close(descriptor)
      throw error
    }
    guard current.st_dev == plan.directoryDevice, current.st_ino == plan.directoryInode else {
      close(descriptor)
      throw POSIXError(.ESTALE)
    }
    return descriptor
  }

  /// Every outcome that is not an unlink cowork performed leaves the file
  /// cowork created gone from that name — a replacement is somebody else's
  /// inode, not this one — so each of them reports `alreadyAbsent`.
  private static func remove(
    _ name: String, from directory: Int32, ownedBy token: String, matching held: Int32? = nil,
  ) throws -> Removal {
    var current = stat()
    guard fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno == ENOENT {
        return .absent
      }
      throw failure()
    }
    guard current.st_mode & S_IFMT == S_IFREG, current.st_uid == geteuid() else {
      return .retained("retained replacement launch file")
    }
    let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { throw failure() }
    defer { close(descriptor) }
    guard try owns(descriptor, token: token) else {
      return .retained("retained launch file with unproven ownership")
    }
    var opened = stat()
    guard fstat(descriptor, &opened) == 0,
          fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure() }
    if let held, try !matches(held, file: opened) {
      return .retained("retained replacement launch file")
    }
    guard current.st_dev == opened.st_dev, current.st_ino == opened.st_ino else {
      return .retained("retained replacement launch file")
    }
    guard unlinkat(directory, name, 0) == 0 else { throw failure() }
    return .unlinked
  }

  private static func matches(_ descriptor: Int32, file: stat) throws -> Bool {
    var original = stat()
    guard fstat(descriptor, &original) == 0 else { throw failure() }
    return original.st_dev == file.st_dev && original.st_ino == file.st_ino
  }

  private static func owns(_ descriptor: Int32, token: String) throws -> Bool {
    let expected = Array(token.utf8)
    var tag = [UInt8](repeating: 0, count: expected.count + 1)
    let size = tag.withUnsafeMutableBytes {
      fgetxattr(descriptor, attribute, $0.baseAddress, $0.count, 0, 0)
    }
    if size < 0, errno != ENOATTR, errno != ERANGE {
      throw failure()
    }
    return size == expected.count && Array(tag.prefix(size)) == expected
  }

  private static func failure() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
