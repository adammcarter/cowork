import Darwin
import Foundation

/// Real Darwin ACLs on disposable test files; independent of production helpers.
public enum FileACL {
  /// Adds an allow entry for the everyone group, as `chmod +a` would, without
  /// running chmod: the ACL is built and set in this process.
  public static func grantEveryone(_ path: String, inheriting: Bool = false) throws {
    guard let acl = acl_init(1) else { throw fault() }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var list: acl_t? = acl
    var entry: acl_entry_t?
    guard acl_create_entry(&list, &entry) == 0, let entry else { throw Self.fault() }
    guard acl_set_tag_type(entry, ACL_EXTENDED_ALLOW) == 0 else { throw Self.fault() }
    // The everyone group's well-known identifier on every Mac (gid 12).
    guard var everyone = UUID(uuidString: "ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C")?.uuid
    else { throw Self.fault() }
    guard withUnsafeMutableBytes(of: &everyone, { acl_set_qualifier(entry, $0.baseAddress) }) == 0
    else { throw Self.fault() }
    try grant(entry)
    if inheriting {
      var flags: acl_flagset_t?
      guard acl_get_flagset_np(UnsafeMutableRawPointer(entry), &flags) == 0, let flags
      else { throw Self.fault() }
      guard acl_add_flag_np(flags, ACL_ENTRY_FILE_INHERIT) == 0,
            acl_add_flag_np(flags, ACL_ENTRY_DIRECTORY_INHERIT) == 0
      else { throw Self.fault() }
    }
    guard acl_set_file(path, ACL_TYPE_EXTENDED, list) == 0 else { throw Self.fault() }
  }

  public static func hasEntries(_ path: String) throws -> Bool {
    var status = stat()
    guard lstat(path, &status) == 0 else { throw POSIXError(.ENOENT) }
    guard let acl = acl_get_file(path, ACL_TYPE_EXTENDED) else {
      if errno == ENOENT {
        return false
      }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t?
    return acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == 0
  }

  /// Read, write, execute, append and the attribute and security reads and
  /// writes `chmod +a` was asked for.
  private static func grant(_ entry: acl_entry_t) throws {
    var permissions: acl_permset_t?
    guard acl_get_permset(entry, &permissions) == 0, let permissions else { throw fault() }
    acl_clear_perms(permissions)
    let granted: [acl_perm_t] = [
      ACL_READ_DATA, ACL_WRITE_DATA, ACL_EXECUTE, ACL_APPEND_DATA,
      ACL_READ_ATTRIBUTES, ACL_WRITE_ATTRIBUTES,
      ACL_READ_EXTATTRIBUTES, ACL_WRITE_EXTATTRIBUTES, ACL_READ_SECURITY,
    ]
    for permission in granted {
      guard acl_add_perm(permissions, permission) == 0 else { throw fault() }
    }
  }

  private static func fault() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EINVAL)
  }
}
