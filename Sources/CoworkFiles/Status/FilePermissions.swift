import Darwin
import Foundation

/// The account boundary shared by every filesystem creator. Never changes umask.
public enum FilePermissions {
  //: @use-case:files.status.an_extended_acl_is_detected_and_stripped#code
  public static func hasACL(_ descriptor: Int32) throws -> Bool {
    guard let acl = acl_get_fd(descriptor) else {
      // Darwin returns ENOENT when an existing inode has no extended ACL.
      if errno == ENOENT {
        return false
      }
      throw failure()
    }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t?
    if acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == 0 {
      return true
    }
    // Darwin reports EINVAL at the end of an ACL, including an empty ACL.
    guard errno == EINVAL else { throw failure() }
    return false
  }

  //: @use-case:end files.status.an_extended_acl_is_detected_and_stripped#code

  public static func stripACL(_ descriptor: Int32) throws {
    guard let acl = acl_init(0) else { throw failure() }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    guard acl_set_fd(descriptor, acl) == 0 else { throw failure() }
  }

  /// Sockets cannot be opened as files. Their already-private parent protects
  /// this pathname operation; ordinary files use the descriptor overload.
  public static func stripACL(at path: String) throws {
    guard let acl = acl_init(0) else { throw failure() }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    guard acl_set_file(path, ACL_TYPE_EXTENDED, acl) == 0 else { throw failure() }
  }

  //: @use-case:files.status.only_new_directories_are_created_and_they_are_private#code
  /// Only newly created directories are changed; existing workspaces stay theirs.
  public static func createDirectories(at url: URL) throws {
    var status = stat()
    if lstat(url.path, &status) == 0 {
      return
    }
    guard errno == ENOENT else { throw failure() }
    try createDirectories(at: url.deletingLastPathComponent())
    do { try createDirectory(at: url) } catch CocoaError.fileWriteFileExists {
      // Another creator won; callers validate any directory they rely on.
    }
  }

  //: @use-case:end files.status.only_new_directories_are_created_and_they_are_private#code

  public static func createDirectory(at url: URL) throws {
    guard mkdir(url.path, 0o700) == 0 else {
      if errno == EEXIST {
        throw CocoaError(.fileWriteFileExists)
      }
      throw failure()
    }
    let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { throw failure() }
    defer { close(descriptor) }
    guard fchmod(descriptor, 0o700) == 0 else { throw failure() }
    try stripACL(descriptor)
  }

  private static func failure() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
