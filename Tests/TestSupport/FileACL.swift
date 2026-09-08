import Darwin
import Foundation

/// Real Darwin ACLs on disposable test files; independent of production helpers.
public enum FileACL {
  public static func grantEveryone(_ path: String, inheriting: Bool = false) throws {
    let command = Process()
    command.currentDirectoryURL = URL(filePath: "/")
    command.executableURL = URL(filePath: "/bin/chmod")
    let flags = inheriting ? ",file_inherit,directory_inherit" : ""
    let permissions = [
      "read",
      "write",
      "execute",
      "append",
      "readattr",
      "writeattr",
      "readextattr",
      "writeextattr",
      "readsecurity",
    ].joined(separator: ",")
    command.arguments = [
      "+a",
      "everyone allow \(permissions)\(flags)",
      path,
    ]
    try command.run()
    command.waitUntilExit()
    guard command.terminationStatus == 0 else { throw POSIXError(.EINVAL) }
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
}
