import CoworkContract
import CoworkFiles
import CoworkRecords
import Darwin
import Foundation

actor FileWorkspaces: WorkspaceProvisioning {
  private let root: URL
  init(root: URL) {
    self.root = root.deletingLastPathComponent().resolvingSymlinksInPath()
      .appending(path: root.lastPathComponent)
  }

  func provision(for id: DispatchID) throws -> WorkspaceLease {
    try FilePermissions.createDirectories(at: root)
    try validateRoot()
    let path = root.appending(path: id.value)
    try FilePermissions.createDirectory(at: path)
    do { return try identity(path.path) } catch {
      try FileManager.default.removeItem(at: path)
      throw error
    }
  }

  func reclaim(_ workspace: WorkspaceLease) throws {
    try validateRoot()
    let url = URL(filePath: workspace.path).standardizedFileURL
    guard url.deletingLastPathComponent().path == root.path,
          DispatchID(url.lastPathComponent) != nil else { throw CocoaError(.fileWriteNoPermission) }
    var status = stat()
    if lstat(workspace.path, &status) != 0, errno == ENOENT {
      return
    }
    guard try identity(workspace.path) == workspace
    else { throw CocoaError(.fileWriteNoPermission) }
    // Detach before recursive removal, then check the moved inode again. If a
    // same-uid writer swapped the entry, retain it instead of deleting it.
    let quarantine = root.appending(path: ".reclaim-\(UUID().uuidString)")
    guard rename(workspace.path, quarantine.path) == 0 else { throw failure() }
    let moved = try identity(quarantine.path)
    guard moved.device == workspace.device, moved.inode == workspace.inode else {
      _ = renamex_np(quarantine.path, workspace.path, UInt32(RENAME_EXCL))
      throw CocoaError(.fileWriteNoPermission)
    }
    try FileManager.default.removeItem(at: quarantine)
  }

  private func validateRoot() throws {
    var status = stat()
    guard lstat(root.path, &status) == 0,
          status.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
  }

  private func identity(_ path: String) throws -> WorkspaceLease {
    var status = stat()
    guard lstat(path, &status) == 0 else { throw failure() }
    guard status.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
    return WorkspaceLease(
      path: path,
      device: UInt64(UInt32(bitPattern: status.st_dev)),
      inode: UInt64(status.st_ino),
    )
  }

  private func failure() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
